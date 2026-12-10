---
name: sync-workspace
description: Generate or refresh OpenCI workspace path accessors, iOS bundle IDs, and team secret references in a local workflow checkout. Use when asked to run openci sync or update paths.g.dart, bundle_ids.g.dart, or secrets.g.dart.
---

Call the OpenCI MCP tool `sync_workspace` with the absolute path of the requested checkout in `directory`. Omit `mode` to run both generators, or pass `paths` or `secrets` to select a generator.

For an iOS workflow, use `mode: "paths"` (CLI: `openci sync --paths`). This also generates `openci/generated/bundle_ids.g.dart` from literal `PRODUCT_BUNDLE_IDENTIFIER` values on application targets in `Release` and `Release-<flavor>` configurations. IDs supplied through variables or xcconfig files are currently skipped.

In a TestFlight workflow, import the generated file and pass the matching accessor to `releaseIos()`, for example `bundleId: BundleIds.org.openci.dashboard.prod`. Read the generated accessors for the user's checkout before selecting an ID.

Secret generation uses the CLI’s active team and generates references to secret names. If authentication fails, use `openci status` to check the active team and profile. Report the generated files and any errors; one generator can succeed even when the other fails.

If the tool is unavailable, run `openci sync`, `openci sync --paths`, or `openci sync --secrets` in the requested checkout.
