# Linux and macOS concurrency

[Incus](INCUS.md) and [Orchard](ORCHARD.md) use the same durable queue. An
operator can reserve separate slots for each backend. The scheduler takes the
oldest visible job whose backend has room. Busy Linux VMs cannot consume slots
reserved for macOS, and idle macOS slots cannot be borrowed for Linux.

1. Check each host's CPU, memory, available VM slots and storage throughput.
   Include other workloads on those hosts. Linux Medium and Large use the same
   Incus pool. Leave room for Postgres and the runtime on the CI host.
2. Keep Compose `BUILD_WORKERS` at least two above the **total** VM limit so
   GitHub synchronization and stale worker recovery can run. Drain builds before
   recreating the runtime or its Orchard relay to change this environment value.
3. Apply `20261231160000_build_capacity.sql` with pgmq supporting conditional
   reads (tested on 1.5.1). This preserves existing leases, queued messages and
   the shared limit. Then use a trusted database session to reserve slots.

For example, with at least six workers, allow three Linux and one macOS VM.

```sql
update private.build_dispatch set capacity = 4, macos_capacity = 1;
```

`capacity` is the total limit. The Linux limit is `capacity - macos_capacity`.
Setting `macos_capacity` to zero pauses new macOS builds. Setting it equal to
the total pauses new Linux builds. Setting it to `NULL` restores the shared
pool. Changing limits does not stop active builds. Cleanup and recovery retain
their slots until VM removal is confirmed. If the new total is already occupied,
new work waits for leases to drain.

Verify overlap and queue time in `public.build_runs.started_at` and
`public.build_jobs.created_at`. Check active and waiting leases with:

```sql
select machine, count(slot) as active, count(*) filter (where slot is null) as waiting
from private.build_requests
group by machine;
```
