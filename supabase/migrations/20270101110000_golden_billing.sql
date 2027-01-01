-- Keep the original validation, idempotency and ownership checks behind one
-- entry point. Only its owner may call the underlying transfer directly.
alter function private.golden_action(uuid,jsonb) rename to golden_transfer;
revoke execute on function private.golden_transfer(uuid,jsonb)
  from public,anon,authenticated,service_role,genuineci_artifact_api;

create function private.golden_action(uid uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  result jsonb;
  action text := p->>'action';
begin
  if action in ('upload','start') then
    -- Authorize the team and repository before disclosing any billing state.
    perform private.golden_transfer(uid, p || '{"action":"prepare"}'::jsonb);
  else
    result := private.golden_transfer(uid,p);
    -- Preserve access to completed results and the normal expiry response.
    if action <> 'status' or result->>'status' is distinct from 'QUEUED' then
      return result;
    end if;
  end if;

  -- A stale verification is a normal wait for the verifier. A missing card
  -- needs human action. Only the queue may admit a VM after a fresh check.
  if exists (
    select from private.billing_settings s
    where s.mode in ('test','live') and not exists (
      select from private.billing_accounts a
      where a.team_id=(p->>'teamId')::uuid and a.mode=s.mode
        and a.registered and a.verified_at is not null
    )
  ) then
    return coalesce(result,'{}'::jsonb) || '{"status":"CARD_REQUIRED"}'::jsonb;
  end if;
  return coalesce(result,private.golden_transfer(uid,p));
end;
$$;
revoke execute on function private.golden_action(uuid,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function private.golden_action(uuid,jsonb) to genuineci_artifact_api;
