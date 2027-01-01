# macOS builds with Orchard

The private build worker owns one Tart VM for each `macos-latest` run. It uses
the Orchard v1 API to create and delete the VM and a separate WebSocket exec for
each command. The same queue, deadline, cancellation, Vault and log handling
apply to [Linux builds](INCUS.md) and macOS.

## Configure the worker

1. Apply migrations through `20261231143009_orchard_builds.sql`. Drain active
   jobs, deploy the private runtime and rebuild the Dart planner before enabling
   a macOS workflow. Older requests default to Linux.
2. Use a clean arm64 macOS image with an SSH-ready `admin` user, Git supporting
   `--config-env`, Xcode and Flutter in `/Users/admin/fvm/default` and
   `/Users/admin/fvm/versions/<version>`. The Dashboard check uses 3.50.3. Each
   VM requests one Tart slot, four cores and 8192 MiB. Isolate guests from host
   credentials, the management network and each other.
3. Set `ORCHARD_ORIGIN` (HTTPS origin without trailing slash), `ORCHARD_IMAGE`
   (for example `base-macos`), `ORCHARD_ACCOUNT` and `ORCHARD_TOKEN` in the
   private `supabase/.env.build`. Grant the service account only `compute:read`,
   `compute:write` and `compute:connect`. These are controller-wide permissions.
   Keep the credentials out of the VM, planner, Dashboard and public webhook.
4. For private CAs, include both controller and Incus trust roots in the PEM
   bundle mounted via `INCUS_CA_FILE`. If the controller presents a CA
   certificate as its own leaf, Edge Runtime rejects it. In that case use a
   local TCP relay in the worker's network namespace and set
   `ORCHARD_ORIGIN=http://127.0.0.1:19143`. The relay must verify the upstream
   certificate and hostname. Never publish the relay port. Example Nginx
   configuration with `network_mode: service:build-runtime` in a Compose
   override:

   ```nginx
   events {}
   stream {
     server {
       listen 127.0.0.1:19143;
       proxy_pass orchard.example.org:16443;
       proxy_ssl on;
       proxy_ssl_server_name on;
       proxy_ssl_name orchard.example.org;
       proxy_ssl_trusted_certificate /etc/nginx/orchard.pem;
       proxy_ssl_verify on;
       proxy_connect_timeout 10s;
       proxy_timeout 25h;
     }
   }
   ```

   When replacing `build-runtime`, drain jobs first and recreate the relay after
   the worker. A targeted Compose update with `--no-deps` can leave the relay
   running in the previous worker's network namespace. Check that the relay's
   `HostConfig.NetworkMode` matches `container:<current worker ID>`. Before
   resuming builds, verify that an unauthenticated request to
   `http://127.0.0.1:19143/v1/vms` from the worker returns HTTP 401. A relay
   health check should test both the worker port and the relay port.

## Enable a repository

The existing `linux_ci` flag gates webhook intake for both platforms. The macOS
list starts empty even if all Linux workflows are allowed. Add only reviewed
workflows because each receives [team secrets](SECRETS.md).

```sql
update public.github_repositories
set macos_workflows = array['openci/apps/dashboard/macos/ci.dart']
where host = 'github.com' and app_id = <app-id> and team_id = '<team-uuid>'
  and full_name = 'openci-org/openci' and linux_ci and not needs_authorization;
```

Open a same-repository PR changing that file. Verify the Check, log updates and
VM removal. The controller sees fixed exec commands. The worker sends the Dart
adapter, then each command's argv, directory and environment over stdin. Only
the final workflow receives team secrets. No guest daemon is required. A retry
retains the planned machine and checkout. After a lost heartbeat the reaper uses
the lease-derived VM name and recorded Orchard UID, and retains the slot until
removal is confirmed. Keep the controller and credentials available until all
leases have drained.
