---
name: retry-ci-job
description: Retry a specific OpenCI job through MCP when the user asks to run it again at its original commit.
---

# Retry an OpenCI job

Use the OpenCI MCP tools with the CLI's active team. If the server reports a login or team error, use `openci status` to check the active profile and team.

1. Use `find_jobs` to match the requested commit, workflow, and matrix variant. Search by `pr_url` or by `repository` and a full `commit_sha`. For the current PR head, include its full SHA with `pr_url`. Follow `next_cursor` with the same filters if needed.
2. The MCP tool accepts `macos-latest` jobs in `SUCCESS`, `FAILURE`, `CANCELLED`, or `TIMED_OUT`. Call `retry_job` with the selected `job_id` and its `retry_count` as `expected_retry_count`. A successful call queues one new attempt at the original commit.
3. If resending the same request after a transport error, reuse both argument values. If the tool reports that the attempt changed, refresh the job with `find_jobs` and report its status. Use a new count only for a separate requested retry.
