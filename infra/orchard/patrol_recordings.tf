resource "google_storage_bucket" "patrol_recordings" {
  name                        = "${local.project_id}-openci-patrol-recordings"
  location                    = local.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  lifecycle_rule {
    condition { age = 3 }
    action { type = "Delete" }
  }
  soft_delete_policy { retention_duration_seconds = 0 }
}

resource "google_firebase_storage_bucket" "patrol_recordings" {
  provider  = google-beta
  project   = local.project_id
  bucket_id = google_storage_bucket.patrol_recordings.name
}

# The executor signs and verifies individual transfers. Clients use signed GETs.
resource "google_storage_bucket_iam_member" "patrol_recordings" {
  for_each = toset(["objectCreator", "objectViewer"])
  bucket   = google_storage_bucket.patrol_recordings.name
  role     = "roles/storage.${each.key}"
  member   = "serviceAccount:openci-executor@${local.project_id}.iam.gserviceaccount.com"
}

resource "google_firebaserules_ruleset" "patrol_recordings" {
  project    = local.project_id
  depends_on = [google_firebase_storage_bucket.patrol_recordings]

  lifecycle { create_before_destroy = true }
  source {
    files {
      name    = "storage.rules"
      content = <<-RULES
        rules_version = '2';
        service firebase.storage {
          match /b/{bucket}/o/{file=**} {
            allow read, write: if false;
          }
        }
      RULES
    }
  }
}

resource "google_firebaserules_release" "patrol_recordings" {
  project      = local.project_id
  name         = "firebase.storage/${google_firebase_storage_bucket.patrol_recordings.bucket_id}"
  ruleset_name = google_firebaserules_ruleset.patrol_recordings.id
}
