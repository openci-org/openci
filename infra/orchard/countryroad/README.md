# Orchard on countryroad

OpenCI sends build dispatch, guest startup, guest events and recovery requests to `https://100.69.233.85:16443`. Both the Linux and macOS workers report to this controller. When the host is powered down, new jobs wait until the controller and an eligible worker are available. The controller stores its database, TLS key and account configuration under `~/.local/share/openci-orchard-controller`. Preserve this directory when replacing the host.

## Controller

Install Orchard on countryroad and enable systemd user lingering for the `countryroad` account. Run `prepare-controller.sh` alongside `controller.service` as that user. The script initializes a new controller on loopback port 16444. On subsequent runs it keeps the current database, credentials and listener. After provisioning the executor and worker accounts, set `ORCHARD_LISTEN=100.69.233.85:16443` in `listen.env`, restart `openci-orchard-controller.service` with `systemctl --user`, and compare the live certificate with `controller-ca.crt`. The user service starts at boot and retries when the Tailscale address is still coming up.

The `build-executor` account needs the Orchard roles `compute:read`, `compute:write` and `compute:connect`. The Mac and Linux workers use their own bootstrap credentials and the roles `compute:read` and `compute:write`. Each worker bootstrap credential pins this controller certificate.

## Functions

Set `ORCHARD_API_URL` to the controller endpoint and `ORCHARD_CA_CERT` to its PEM certificate. Set `ORCHARD_TAILNET_CONFIG` to a JSON object with the following fields.

| Field | Value |
| --- | --- |
| `origin` | Same HTTPS origin as `ORCHARD_API_URL` |
| `servername` | DNS name on the TLS certificate |
| `tag` | Tailscale tag allowed to connect to the controller port |
| `clients` | Object mapping `dispatch`, `executor` and `recovery` to their respective federated client IDs |

Configure each federated identity with the Google service account's numeric subject and authorize key creation for the configured tag. The two guest Functions share the executor identity. Each runtime starts its userspace Tailscale connection on its first Orchard request. The Firebase predeploy hook verifies the hashes of both Tailscale binaries before packaging them. Store the configuration in the protected Functions CD environment and update its numeric version pin.

## Moving traffic

Wait for SQL Connect reservations and controller VMs to drain, then pause the dispatch queue and check both counts again. Preserve each worker's machine ID, slot count and original scheduling state. Verify a new heartbeat from each active worker and keep standby workers paused. Resume dispatch once all four Functions use the new endpoint. Verify a Linux and a macOS PR build, including their guest results, before stopping the old GCE instance.

For rollback, start the retained GCE instance, drain jobs on countryroad and restore the saved worker definitions, controller certificate and Functions environment. Check GCE worker heartbeats and capacity before resuming dispatch. Running jobs belong to the controller that created their VMs.
