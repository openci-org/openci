resource "google_storage_bucket" "goldens" {
  name                        = "${local.project_id}-openci-goldens"
  location                    = local.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  lifecycle_rule {
    condition { age = 1 }
    action { type = "Delete" }
  }
  soft_delete_policy { retention_duration_seconds = 0 }
}

locals {
  golden_signers = toset(["openci-dispatch", "openci-executor"])
  golden_objects = {
    upload_source = ["openci-dispatch", "objectCreator", "sources/"]
    source_status = ["openci-dispatch", "objectViewer", "sources/"]
    result_read   = ["openci-dispatch", "objectViewer", "results/"]
    source_read   = ["openci-executor", "objectViewer", "sources/"]
    result_create = ["openci-executor", "objectCreator", "results/"]
  }
}

resource "google_storage_bucket_iam_member" "golden_objects" {
  for_each = local.golden_objects
  bucket   = google_storage_bucket.goldens.name
  role     = "roles/storage.${each.value[1]}"
  member   = "serviceAccount:${each.value[0]}@${local.project_id}.iam.gserviceaccount.com"
  condition {
    title      = each.key
    expression = "resource.name.startsWith('projects/_/buckets/${google_storage_bucket.goldens.name}/objects/${each.value[2]}')"
  }
}

resource "google_project_iam_custom_role" "golden_sign_url" {
  role_id     = "openciGoldenUrlSigner"
  title       = "OpenCI golden transfer URL signer"
  permissions = ["iam.serviceAccounts.signBlob"]
}

resource "google_service_account_iam_member" "golden_sign_url" {
  for_each           = local.golden_signers
  service_account_id = "projects/${local.project_id}/serviceAccounts/${each.key}@${local.project_id}.iam.gserviceaccount.com"
  role               = google_project_iam_custom_role.golden_sign_url.name
  member             = "serviceAccount:${each.key}@${local.project_id}.iam.gserviceaccount.com"
}
