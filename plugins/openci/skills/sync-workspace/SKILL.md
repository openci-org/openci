---
name: sync-workspace
description: Generate or refresh OpenCI workspace path accessors and team secret references in a local workflow checkout. Use when asked to run openci sync or update paths.g.dart or secrets.g.dart.
---

Call the OpenCI MCP tool `sync_workspace` with the absolute path of the requested checkout in `directory`. Omit `mode` to run both generators, or pass `paths` or `secrets` to update just that file.

Path generation works locally. Secret generation uses the CLI’s active team and generates references to secret names. If authentication fails, use `openci status` to check the active team and profile. Report the generated files and any errors; one generator can succeed even when the other fails.

If the tool is unavailable, run `openci sync`, `openci sync --paths`, or `openci sync --secrets` in the requested checkout.
