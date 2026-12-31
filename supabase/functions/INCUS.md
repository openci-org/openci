# Linux builds with self-hosted Supabase

One Edge Function invocation owns a single disposable Incus VM. Only a trusted
scheduler can submit commands. The Dashboard can cancel or retry an existing job
by ID. It cannot supply a command, revision, credential or VM setting. See
[GitHub setup](GITHUB.md) to enable automatic builds.

## Host and database

1. Use a dedicated Incus project with an isolated network and a ZFS pool. Set
   CPU, memory, network and boot settings in a profile. Its `root` disk must be
   mounted at `/` on that pool. For the Direct Kernel Boot image use
   `size=80GB`, `io.bus=virtio-blk` and `security.secureboot=false`. Keep
   `incus-agent` and agent metrics enabled. Prepare a clean image with
   `/home/admin`, `/usr/sbin/runuser`, `/usr/bin/timeout`, `/usr/bin/getent` and
   no credentials or shared mounts. Before requesting a checkout token, the
   worker waits for the VM to resolve the GitHub host. Restrict access from the
   guest to private services and the management plane.
2. Apply the migrations to a Supabase Postgres instance with `pgmq`, `pg_cron`,
   `pg_net` and the `supabase_realtime` publication available. Keep `private`,
   `pgmq` and `net` outside exposed API schemas. Leave the worker URL unset
   until the dedicated runtime is reachable from Postgres.
3. Set these variables in `supabase/.env.build` on the server. Keep the file
   private. The VM receives only argument arrays and the build user's
   environment.

| Variable                  | Value                                                                                                                                            |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| `SUPABASE_DB_URL`         | Direct database URL for the scheduler with access to the private tables, queue and build tables. Use a hostname resolvable inside the container. |
| `BUILD_WORKER_DB_URL`     | Separate direct database URL with the [worker role](SECRETS.md).                                                                                 |
| `INCUS_ORIGIN`            | HTTPS origin without a trailing slash                                                                                                            |
| `INCUS_PROJECT`           | Dedicated project name                                                                                                                           |
| `INCUS_TOKEN`             | Project-restricted Incus bearer token with access to the pool, profile, image, operations and instances, valid through execution and recovery    |
| `INCUS_PROFILE`           | Profile name                                                                                                                                     |
| `INCUS_POOL`              | ZFS pool name                                                                                                                                    |
| `INCUS_IMAGE_FINGERPRINT` | Full 64-character fingerprint of the local Linux VM image                                                                                        |
| `BUILD_LOG_SECRETS`       | Optional JSON array of exact strings to mask in each output stream. Encoded or transformed values require their own entries.                     |

## Start the worker

From the checkout root run
`docker compose -p genuineci-build -f supabase/runtime/compose.yaml up -d --build`
with `SUPABASE_NETWORK` set to the private Docker network used by Postgres and
`INCUS_CA_FILE` set to the absolute path of the PEM CA bundle for Incus. The
compose file sets `SSL_CERT_FILE` and `DENO_TLS_CA_STORE=mozilla,system` for
both HTTPS and WSS. Keep port 9000 internal. Use a separate network alias if
multiple stacks share the same Docker network.

Use `per_request` and keep `BUILD_WORKERS` at least two above database capacity
for GitHub synchronization and recovery. The database defaults to one slot. The
worker timeout allows five minutes beyond the maximum 24-hour build for startup
and cleanup. The CPU and memory limits apply to the Edge worker, independently
of the VM limits.

Enable dispatch from a trusted database session after startup.

```sql
update private.build_dispatch
set worker_url = 'http://build-runtime:9000/build-worker', capacity = 1;
```

To isolate Linux and macOS limits, see [VM concurrency](CAPACITY.md). Cron wakes
the runtime every five seconds when there is work. Each POST has a single-use,
30-second credential. The main service acknowledges dispatch and keeps a
dedicated worker request open until cleanup. The database stores the
authoritative outcome. To drain before maintenance, stop submitting work, wait
for `private.build_requests` to empty, then clear `worker_url`. Clearing the URL
also stops orphan recovery.

## Run a test job

Choose a test team. Supply one argument array per step. The worker runs each
command directly as `admin` in `/home/admin`, stopping on the first nonzero
exit. Set an optional third argument for a deadline of 1–86400 seconds (default
3600). VM readiness is based on guest processes. A build that needs Docker
should check Docker readiness separately.

```sql
select private.enqueue_build(
  '<team-uuid>',
  '[["/usr/local/bin/dart","--version"],["/usr/bin/vmstat","1","10"]]'::jsonb
);

select j.id, j.status, r.id as run_id, s.position, s.exit_code
from public.build_jobs j
left join public.build_runs r on r.job_id = j.id
left join public.build_steps s on s.run_id = r.id
where j.id = '<job-uuid>' order by s.position;
```

Current members can read all four tables and call `public.cancel_build(job_id)`.
For live logs subscribe to `INSERT` on `public.build_log_chunks` filtered by
`run_id`. Catch up after reconnect by step position and `sequence` within each
step. Each `entries` array contains `stream` and `text` objects. The worker
flushes every two seconds, before exceeding 64 KiB, and at step completion. A
failed write or more than 4 MiB of pending writes aborts the build. Cron deletes
chunks after 14 days.

The dispatcher reserves a slot and run atomically. Workers renew the lease and
check cancellation every five seconds. After two minutes without a heartbeat, a
recovery worker checks outstanding Incus operations and the persisted ownership
marker. It removes the matching VM without re-executing the commands. A failed
cleanup retains the slot for the next sweep. A crash can lose the last unflushed
log data. Preserve the Incus project and endpoint and rotate expired credentials
before resuming recovery.
