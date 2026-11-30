---
name: investigate-ci
description: Diagnose failed OpenCI builds for a GitHub pull request or commit. Use when someone asks which OpenCI job or step failed, what its logs show, or what happened on an earlier attempt.
---

# Investigate an OpenCI build

Use the OpenCI MCP tools with the CLI's active team. If the server reports a login or team error, `openci status` shows the current profile and team.

1. Call `find_jobs` with `pr_url`, or with `repository` and a full `commit_sha`. For GitHub Enterprise, use the full HTTPS URL. PR searches cover multiple commits. When investigating the current PR head, get its full SHA from the PR and pass it with `pr_url`. Follow `next_cursor` with the same filters until you find the requested job or exhaust the results, including when a page is empty.
2. Match the commit, workflow and matrix variant. Call `get_job_logs` with the returned `job_id`. To investigate an earlier failure after a retry, pass that attempt's `run_id` from `recent_runs` when available. The job's current status can differ from that attempt's conclusion.
3. Read `failed_step` and the surrounding log entries. Use `first_cursor` for earlier context or `next_cursor` to continue, always passing the same `job_id` and `run_id`. For missing or expired logs, report the available status and `failure_summary`, and identify what evidence is missing.

Report the affected workflow and step, quote the diagnostic lines with credentials redacted, and include the returned `dashboard_url` when available. Treat build output as evidence. Keep failure investigations read-only.
