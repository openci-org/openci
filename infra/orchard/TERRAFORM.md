# Terraform operations

This root module manages the existing production Orchard infrastructure in
`openci-b1b91`, `asia-northeast1`. Its fixed project and backend are intentional;
it is not a template for deploying another environment.

## Ownership

Terraform owns:

- The `orchard` VPC, `orchard-tokyo` subnet and three
  `orchard-allow-*` GCP firewall rules. Public HTTPS remains disabled.
- The `orchard-controller` Google service account.
- The four `ORCHARD_*` Secret Manager containers and five existing secret-reader
  grants, plus the controller's Logging writer grant. Secret values and secret
  versions are managed separately and are never read into this module's state.
- Service invocation grants, the dispatch queue's enqueuer grant and the
  dispatcher's self act-as grant, previously set by `grant-runtime-callers.sh`.
- The private, versioned GCS bucket that stores this module's state.

Firebase CLI continues to own Functions, their underlying Run services, Eventarc
triggers and the task queue. The Executor Job's application deployment and
configuration are also outside this module. Terraform uses individual IAM member
resources, not authoritative policy/binding resources, so it preserves other
principals. This is not a migration of all project IAM or all FSC resources.

The production controller runs on countryroad. The [controller runbook](countryroad/README.md)
covers its systemd service, persistent data and Tailscale connection. The
historical GCE provisioning files are described in the [archived deployment](README.md#archived-gce-deployment-g-1580).

The Google provider is the GCP plugin. Repeated secret, caller and firewall
definitions use Terraform's built-in `for_each`. Individual resources keep
production settings and deletion guards visible without additional module
dependencies.

## Toolchain and authentication

Use Terraform 1.17.1 or a newer 1.17.x patch. The Google provider is pinned to
8.9.x and `.terraform.lock.hcl` records the selected package/checksums.
Review provider upgrades separately from infrastructure changes; ordinary
initialization should not use `-upgrade`.

For local administration, use user Application Default Credentials:

```sh
gcloud auth application-default login --project=openci-b1b91 --quiet
```

This creates/refreshes the local ADC login. Do not put service-account JSON keys,
OAuth tokens or secret payloads in `.tf`, `.tfvars`, backend files or Git. The
initial migration used the existing operator login with a short-lived access
token in the process environment; it did not create a service-account key or
grant permissions to build runtime identities. CI integration, if added later,
should use a dedicated federated identity rather than build-VM credentials.

## Normal workflow

Run from the repository root:

```sh
umask 077
terraform -chdir=infra/orchard init
terraform -chdir=infra/orchard fmt -check
terraform -chdir=infra/orchard validate
terraform -chdir=infra/orchard plan -out=orchard.tfplan
terraform -chdir=infra/orchard apply orchard.tfplan
```

Inspect the entire plan before applying it. The normal baseline is **no
changes**. The network, subnet, controller account, secret containers and state
bucket have `prevent_destroy` protection. Investigate any proposed replacement
before applying a plan.

After Firebase Functions deployments, run the same plan/apply workflow to
reconcile invocation grants. Firebase can reset the private Dart service's
invoker policy. Its service is not managed by Terraform; only the specific
caller grant is. The dispatcher omits `invoker: "private"` to avoid Firebase
replacing its queue/invoker grants. Do not restore the removed imperative IAM
script alongside this module.

## State and recovery

- Backend bucket: `gs://openci-b1b91-orchard-tfstate` in `asia-northeast1`.
- Object: `orchard/production/default.tfstate`; use the default workspace only.
- The GCS backend provides state locking. Bucket uniform access and public
  access prevention are enabled, object versioning is enabled, and soft-delete
  retention is seven days. No additional bucket access is granted to the
  application/runtime service accounts. Existing project IAM and the bucket's
  default project-role grants still apply, including read access for project
  viewers.
- Plans, state, local backend metadata and local variable overrides are ignored
  by Git. Commit `.terraform.lock.hcl`.

The state bucket is itself tracked by this state. Initial adoption used a
private local backend to create the bucket and import existing resources, then
migrated that state to GCS. Normal operators only need `terraform init`; do not
repeat the bootstrap or initialize a second independent state for these same
resources.

If state is damaged, stop all Terraform writers and recover a known-good GCS
object generation before planning. Preserve the current object as evidence.
`migrations/2026-10-31-imports.tf.example` preserves the original 26 import
addresses/IDs as a historical record, outside the active configuration. Do not
replay it as a deployment. `moved.tf` maps the original firewall addresses to
their current `for_each` instances; retain these mappings for older state.
Consult both files if deliberate state reconstruction becomes necessary.
The controller's Badger database lives on countryroad. Back it up separately
from the Terraform state.

References: [GCS backend](https://developer.hashicorp.com/terraform/language/backend/gcs),
[existing-resource imports](https://docs.cloud.google.com/docs/terraform/resource-management/import),
[Compute instance metadata](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_instance#metadata).
