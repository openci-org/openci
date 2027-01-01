# Firebase Hosting

The [Dashboard workflow](../openci/apps/dashboard/web/hosting.dart) uses
`firebase.json` to deploy the Flutter web build to the dashboard-openci site.
The [Website workflow](../openci/apps/website/website_cicd.dart) uses its own
[Hosting configuration](../apps/website/firebase.json).

The [Supabase runtime](../supabase/runtime/README.md) runs the backend.
The [Data Connect schema](dataconnect/SCHEMA.md), SQL migrations and
[former billing policy](functions/BILLING.md) are historical references for
[importing and reconciling existing data](../supabase/tool/migration/README.md).
Do not run the historical SQL against the Supabase database.
