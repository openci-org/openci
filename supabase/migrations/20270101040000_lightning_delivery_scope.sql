-- cache_leases admits only same-repository PRs. Match build_secrets for that
-- event using metadata alone, without decrypting Vault values for the cache.
create or replace function private.issue_build_cache(p_job uuid, p_run uuid, p_owner uuid, p_hash text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update private.build_requests r set cache_hash=p_hash,
    cache_scope=encode(sha256(convert_to(jsonb_build_array(
      l.team_id,l.host,l.app_id,l.installation_id,l.repository_id,l.branch,
      l.workflow_path,l.machine,l.flutter_version,
      (select jsonb_agg(jsonb_build_array(s.id,s.name,extract(epoch from s.updated_at)) order by s.id)
        from public.team_secrets s join private.team_secret_values v on v.secret_id=s.id
        left join private.delivery_secrets d on d.secret_id=s.id
        where s.team_id=l.team_id and s.updated_at<=l.received_at
          and (d.secret_id is null or (d.event='hosting' and d.host=l.host
            and d.app_id=l.app_id and d.repository_id=l.repository_id
            and l.workflow_path=any(d.workflows))))
    )::text,'UTF8')),'hex')
  from private.cache_leases l
  where l.job_id=p_job and l.run_id=p_run and l.owner=p_owner
    and r.job_id=l.job_id and r.cache_hash is null and p_hash ~ '^[a-f0-9]{64}$';
  return found;
end;
$$;
