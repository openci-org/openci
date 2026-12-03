resource "google_service_account" "controller" {
  account_id   = "orchard-controller"
  display_name = "Orchard Controller"

  lifecycle {
    prevent_destroy = true
  }
}
