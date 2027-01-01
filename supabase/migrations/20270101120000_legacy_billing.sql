-- Customer metadata and historical Checkout sessions retain the Firebase team ID.
-- Never accept this identifier from a Dashboard request or change it in Stripe.
alter table private.billing_accounts add column firebase_team_id text,
  add column firebase_expired_session_id text;
create unique index billing_stripe_owner on private.billing_accounts
  ((coalesce(firebase_team_id,team_id::text)));
create unique index billing_original_session on private.billing_accounts
  ((coalesce(firebase_expired_session_id,session_id)));

revoke insert,update on private.billing_accounts from genuineci_billing;
grant insert(team_id,mode),
  update(customer_id,session_id,terms,consent_by,consent_at,registered,
         verified_at,verify_token,verify_until)
  on private.billing_accounts to genuineci_billing;

create function private.guard_firebase_billing() returns trigger
language plpgsql set search_path='' as $$
begin
  if (new.firebase_team_id,new.firebase_expired_session_id) is distinct from
     (old.firebase_team_id,old.firebase_expired_session_id) or
    (old.firebase_team_id is not null and
      (new.team_id,new.mode,new.customer_id) is distinct from (old.team_id,old.mode,old.customer_id)) or
    (old.firebase_team_id is not null and (old.firebase_expired_session_id is null or old.registered)
      and (new.session_id,new.consent_by,new.consent_at,new.terms) is distinct from
          (old.session_id,old.consent_by,old.consent_at,old.terms))
  then raise exception 'Immutable Stripe binding'; end if;
  return new;
end;
$$;
revoke execute on function private.guard_firebase_billing()
  from public,anon,authenticated,service_role,genuineci_billing;
create trigger guard_firebase_billing before update of firebase_team_id,firebase_expired_session_id,team_id,mode,
  customer_id,session_id,consent_by,consent_at,terms on private.billing_accounts
  for each row execute function private.guard_firebase_billing();

-- Operator-only, after inspecting the original registered or expired BillingCardSetup and
-- the Stripe Customer/session. Use a transaction with ROLLBACK for a rehearsal.
create function private.import_firebase_billing(
  p_project text,p_source_team text,p_team uuid,p_uid text,p_customer text,
  p_session text,p_consent_at timestamptz,p_terms text,p_mode text,p_expired boolean default false
) returns void language plpgsql security invoker set search_path='' as $$
declare
  member_id uuid;
  mapped boolean;
begin
  if not coalesce(
    btrim(p_project)<>'' and btrim(p_uid)<>'' and p_source_team ~ '^[^[:space:][:cntrl:]]{1,200}$'
    and p_mode in ('test','live') and p_customer ~ '^cus_[a-zA-Z0-9]+$'
    and p_session ~ ('^cs_'||p_mode||'_[a-zA-Z0-9]+$')
    and p_terms='ci-jpy1-tax-included-monthly-v1' and p_expired is not null
    and isfinite(p_consent_at) and p_consent_at<=now(),false)
  then raise exception 'Invalid Firebase billing evidence'; end if;
  perform from private.billing_settings where mode in ('self_hosted',p_mode) for share;
  if not found or exists(select from private.build_requests where team_id=p_team)
  then raise exception 'Check billing mode and drain builds first'; end if;

  select u.id into member_id from private.firebase_users f
    join auth.users u on u.id=f.user_id
    join public.team_members m on m.user_id=u.id
    join public.teams t on t.id=m.team_id
    where f.project=p_project and f.firebase_uid=p_uid and t.id=p_team
      and u.email_confirmed_at is not null and u.deleted_at is null
      and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())
    for share of f,u,m,t;
  if not found then raise exception 'Unverified consent identity'; end if;

  select project=p_project and firebase_team_id=p_source_team and team_id=p_team
    into mapped from private.firebase_teams
    where team_id=p_team or (project=p_project and firebase_team_id=p_source_team)
    for share;
  -- OpenCI was already active before the generic team importer. Only accept a
  -- unique match in the restricted, operator-created history ledger.
  if not found and to_regclass('genuineci_admin.legacy_jobs') is not null then
    select bool_and(project=p_project and source_team_id=p_source_team and team_id=p_team)
      into mapped from genuineci_admin.legacy_jobs
      where team_id=p_team or (project=p_project and source_team_id=p_source_team);
  end if;
  if mapped is not true then raise exception 'Unverified Firebase team binding'; end if;

  -- Registered consent lets the normal verifier run. Only a fresh Stripe read
  -- can set verified_at. Replays must never overwrite a later card decision.
  -- Expired setups reserve the Customer only. Do not carry over consent.
  insert into private.billing_accounts(
    team_id,mode,firebase_team_id,customer_id,firebase_expired_session_id,
    session_id,consent_by,consent_at,terms,registered
  ) values(p_team,p_mode,p_source_team,p_customer,case when p_expired then p_session end,
    case when not p_expired then p_session end,case when not p_expired then member_id end,
    case when not p_expired then p_consent_at end,case when not p_expired then p_terms end,not p_expired)
  on conflict do nothing;
  if not exists(select from private.billing_accounts
    where team_id=p_team and mode=p_mode and firebase_team_id=p_source_team
      and customer_id=p_customer and
      ((p_expired and firebase_expired_session_id=p_session) or
       (not p_expired and firebase_expired_session_id is null and session_id=p_session
        and consent_by=member_id and consent_at=p_consent_at and terms=p_terms and registered)) for share)
  then raise exception 'Conflicting Stripe binding'; end if;
end;
$$;
revoke execute on function private.import_firebase_billing(text,text,uuid,text,text,text,timestamptz,text,text,boolean)
  from public,anon,authenticated,service_role,genuineci_billing;
