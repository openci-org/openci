-- Operator-only reconciliation. The Edge role can read the current estimate
-- for a verified member. It cannot grant credit, close a month or issue a bill.
create table private.billing_credits (
  team_id uuid not null, mode text not null check (mode in ('test','live','shadow')),
  month date not null check (extract(day from month)=1),
  reference text not null check (btrim(reference)<>''),
  amount_jpy bigint not null check(amount_jpy>0),
  created_at timestamptz not null default now(),
  primary key(team_id,mode,month,reference)
);
create table private.billing_statements (
  team_id uuid not null, mode text not null check(mode in ('test','live','shadow')),
  month date not null check(extract(day from month)=1),
  closed_at timestamptz not null default now(),
  customer_id text,
  linux_minutes bigint not null, mac_minutes bigint not null,
  credit_jpy bigint not null, amount_jpy bigint not null,
  currency text not null check (currency in ('JPY','USD')),
  jpy_per_usd numeric, rate_date date,
  amount_minor bigint not null check(amount_minor>=0),
  invoice_id text unique,
  primary key(team_id,mode,month)
);
create table private.billing_statement_runs (
  team_id uuid not null, mode text not null, month date not null,
  run_id uuid not null, job_id uuid not null, machine text not null,
  started_at timestamptz not null, observed_at timestamptz not null,
  milliseconds bigint not null, incomplete boolean not null,
  primary key(team_id,mode,month,run_id),
  foreign key(team_id,mode,month) references private.billing_statements deferrable initially deferred
);
revoke all on private.billing_credits,private.billing_statements,private.billing_statement_runs
  from public,anon,authenticated,service_role;

create function private.billing_lines(p_team uuid,p_mode text,p_month date)
returns table(run_id uuid,job_id uuid,machine text,started_at timestamptz,
  observed_at timestamptz,milliseconds bigint,incomplete boolean)
language sql stable set search_path='' as $$
  with bounds as (select p_month::timestamp at time zone 'Asia/Tokyo' as lo,
    (p_month+interval '1 month') at time zone 'Asia/Tokyo' as hi)
  select run_id,job_id,machine,started_at,observed_at,
    floor(1000*extract(epoch from least(observed_at,hi)-greatest(started_at,lo)))::bigint,
    incomplete
  from private.billing_runs,bounds
  where team_id=p_team and mode=p_mode and started_at<hi and observed_at>lo
    and observed_at>started_at
$$;

create function private.billing_total(p_team uuid,p_mode text,p_month date)
returns table(linux_minutes bigint,mac_minutes bigint,credit_jpy bigint,amount_jpy bigint)
language sql stable set search_path='' as $$
  with totals as (
    select
      ceil(coalesce(sum(milliseconds) filter (where machine<>'macos-latest'),0)/60000)::bigint linux,
      ceil(coalesce(sum(milliseconds) filter (where machine='macos-latest'),0)/60000)::bigint mac,
      (select coalesce(sum(amount_jpy),0)::bigint from private.billing_credits
        where team_id=p_team and mode=p_mode and month=p_month) credit
    from private.billing_lines(p_team,p_mode,p_month)
  )
  select linux,mac,credit,greatest(0,linux/10+mac-credit) from totals
$$;

create function private.billing_estimate(p_team uuid,p_user uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  m date := date_trunc('month',now() at time zone 'Asia/Tokyo')::date;
  estimate jsonb;
begin
  if not private.billing_member(p_team,p_user) then raise insufficient_privilege; end if;
  select jsonb_build_object('month',to_char(m,'YYYY-MM'),
    'billableMinutes',(linux_minutes+mac_minutes)::text,
    'amountJpyTaxIncluded',amount_jpy::text,
    'nextInvoiceDate',to_char(m+interval '1 month','YYYY-MM-DD'))
  into strict estimate from private.billing_settings s,
    lateral private.billing_total(p_team,s.mode,m);
  return estimate;
end;
$$;

create function private.record_billing_credit(p_team uuid,p_mode text,p_month date,p_reference text,p_jpy bigint)
returns void language plpgsql set search_path='' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_team::text,1));
  if exists (select from private.billing_credits where team_id=p_team and mode=p_mode
      and month=p_month and reference=p_reference and amount_jpy=p_jpy) then return; end if;
  if exists (select from private.billing_statements where team_id=p_team and mode=p_mode and month=p_month)
    then raise exception 'Statement already closed'; end if;
  insert into private.billing_credits(team_id,mode,month,reference,amount_jpy)
    values(p_team,p_mode,p_month,p_reference,p_jpy);
end;
$$;

-- Closure is manual as in the previous system. Lock per team against credit
-- changes and concurrent closes. Never use test/shadow usage for a live bill.
create function private.close_billing_month(p_team uuid,p_mode text,p_month date,
  p_currency text default 'JPY',p_jpy_per_usd numeric default null,p_rate_date date default null)
returns private.billing_statements language plpgsql set search_path='' as $$
declare
  cutoff timestamptz := (p_month+interval '1 month') at time zone 'Asia/Tokyo';
  receipt private.billing_statements;
  customer text;
begin
  if extract(day from p_month)<>1 or cutoff>now() or
    (p_currency='USD' and (coalesce(p_jpy_per_usd,0)<=0 or p_jpy_per_usd>='Infinity'::numeric or p_rate_date is null)) or
    (p_currency='JPY' and (p_jpy_per_usd is not null or p_rate_date is not null))
    then raise exception 'Invalid billing period or rate'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_team::text,1));
  select * into receipt from private.billing_statements
    where team_id=p_team and mode=p_mode and month=p_month;
  if found then
    if (receipt.currency,receipt.jpy_per_usd,receipt.rate_date)
        is distinct from (p_currency,p_jpy_per_usd,p_rate_date)
      then raise exception 'Statement already closed with different terms'; end if;
    return receipt;
  end if;
  if p_mode<>'shadow' then
    select customer_id into strict customer from private.billing_accounts
      where team_id=p_team and mode=p_mode and customer_id is not null for share;
  end if;
  if exists(select from private.billing_runs where team_id=p_team and mode=p_mode and outcome is null
      and started_at<cutoff and observed_at<cutoff) then raise exception 'Unsettled execution'; end if;
  insert into private.billing_statements(team_id,mode,month,customer_id,
    linux_minutes,mac_minutes,credit_jpy,amount_jpy,currency,jpy_per_usd,rate_date,amount_minor)
    select p_team,p_mode,p_month,customer,linux_minutes,mac_minutes,credit_jpy,amount_jpy,
      p_currency,p_jpy_per_usd,p_rate_date,
      case when p_currency='USD' then round(amount_jpy*100::numeric/p_jpy_per_usd)::bigint else amount_jpy end
    from private.billing_total(p_team,p_mode,p_month) returning * into receipt;
  insert into private.billing_statement_runs
    select p_team,p_mode,p_month,l.* from private.billing_lines(p_team,p_mode,p_month) l;
  return receipt;
end;
$$;

-- Link the manually verified Stripe draft before issuing it. Neither this
-- function nor scheduled workers create/finalize/pay an invoice.
create function private.link_billing_invoice(p_team uuid,p_mode text,p_month date,
  p_invoice text,p_customer text,p_currency text,p_amount_minor bigint)
returns void language plpgsql set search_path='' as $$
begin
  update private.billing_statements set invoice_id=p_invoice
    where team_id=p_team and month=p_month and mode=p_mode and mode<>'shadow'
      and customer_id=p_customer and currency=p_currency and amount_minor=p_amount_minor
      and amount_minor>0 and p_invoice ~ '^in_[a-zA-Z0-9]+$'
      and (invoice_id is null or invoice_id=p_invoice);
  if not found then raise exception 'Invoice does not match a closed statement'; end if;
end;
$$;
revoke execute on function private.billing_lines(uuid,text,date),
  private.billing_total(uuid,text,date),private.billing_estimate(uuid,uuid),
  private.record_billing_credit(uuid,text,date,text,bigint),
  private.close_billing_month(uuid,text,date,text,numeric,date),
  private.link_billing_invoice(uuid,text,date,text,text,text,bigint)
  from public,anon,authenticated,service_role;
grant execute on function private.billing_estimate(uuid,uuid) to genuineci_billing;
