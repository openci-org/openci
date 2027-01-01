# Orchard on countryroad

The private Supabase build worker connects to the Orchard controller at `https://100.69.233.85:16443` for macOS jobs. [Linux builds](../../../supabase/functions/INCUS.md) use Incus. The controller stores its database, TLS key and account configuration under `~/.local/share/openci-orchard-controller`. Preserve this directory when replacing the host.

## Controller

Install Orchard on countryroad and enable systemd user lingering for the `countryroad` account. Run `prepare-controller.sh` alongside `controller.service` as that user. The script initializes a new controller on loopback port 16444. On subsequent runs it keeps the current database, credentials and listener. After provisioning the executor and worker accounts, set `ORCHARD_LISTEN=100.69.233.85:16443` in `listen.env`, restart `openci-orchard-controller.service` with `systemctl --user`, and compare the live certificate with `controller-ca.crt`. The user service starts at boot and retries when the Tailscale address is still coming up.

The `build-executor` account needs the Orchard roles `compute:read`, `compute:write` and `compute:connect`. The Mac workers use their own bootstrap credentials and the roles `compute:read` and `compute:write`. Each worker bootstrap credential pins this controller certificate.

## Build runtime

Follow the [Orchard worker setup](../../../supabase/functions/ORCHARD.md)
to configure the private runtime and its verifying TLS relay. Keep the
controller token on the host. Never publish the relay port.

## Moving traffic

Pause new work and drain macOS builds before moving the controller.
Check the [build queue](../../../supabase/functions/CAPACITY.md) and
verify that the controller has no remaining guest VMs. Preserve each
worker's machine ID, slot count and scheduling state. Verify heartbeats
from active workers and keep standby workers paused. Check TLS and
verify a macOS PR build, including logs and VM cleanup, after the move.

The former GCE instance, its disks and its reserved address were retired on 2026-12-03. Recovery on a replacement host requires a copy of countryroad's controller directory, including the database and credentials. Running jobs belong to the controller that created their VMs.
