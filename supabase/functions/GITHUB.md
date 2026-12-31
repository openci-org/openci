# GitHub App connections

Use a separate GitHub App for self-hosting while Firebase still runs builds.
Leave the production App's Webhook URL unchanged. This receiver handles access
changes only. It acknowledges other events without scheduling work.

1. Apply the team migrations and `20261231085251_github_app.sql`. Keep `private`
   outside the schemas exposed by the Data API.
2. Configure the Edge Functions environment below. Use the gateway's public
   HTTPS origin for `<gateway>`.
3. Set the App's OAuth callback to `<gateway>/functions/v1/github-app/callback`
   and the Webhook URL to `<gateway>/functions/v1/github-webhook`. Configure the
   same Webhook secret in GitHub and the function. Preserve the raw request
   bytes when proxying deliveries.
4. Serve both functions with the import map and JWT settings in
   `supabase/config.toml`. The browser redirects and Webhooks are public. Every
   connection POST verifies the caller with Supabase Auth. The receiver verifies
   each delivery signature.
5. Build Dashboard with `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`. Serve
   `/github-auth.html` as a static file on the Dashboard origin before the
   single-page app fallback. Native clients return via
   `genuineci://github-auth`.

| Edge Function variable      | Value                                                                                        |
| --------------------------- | -------------------------------------------------------------------------------------------- |
| `GITHUB_APP_ID`             | Numeric App ID                                                                               |
| `GITHUB_APP_SLUG`           | Slug from the App's public URL                                                               |
| `GITHUB_APP_CLIENT_ID`      | OAuth client ID                                                                              |
| `GITHUB_APP_CLIENT_SECRET`  | OAuth client secret                                                                          |
| `GITHUB_OAUTH_REDIRECT_URI` | Exact callback URL from step 3                                                               |
| `GITHUB_DASHBOARD_URL`      | Web Dashboard origin, including the port for local development                               |
| `GITHUB_WEBHOOK_SECRET`     | Dedicated Webhook signing secret                                                             |
| `GITHUB_API_BASE_URL`       | Optional GitHub Enterprise API URL including `/api/v3`. Defaults to `https://api.github.com` |

Use `supabase functions serve --env-file supabase/.env.local` for local tests.
Keep credentials on the server. The runtime also supplies `SUPABASE_URL`,
`SUPABASE_ANON_KEY` and `SUPABASE_DB_URL`.

## Verification

Install the App on a repository where you have write access. Connect it from the
selected team's settings and verify a second team cannot claim it. Remove
repository access in GitHub and refresh the team page. The affected repository
should request reauthorization. Restore access, reauthorize, and confirm the
update. Canceling leaves the existing connection unchanged.

The user token is encrypted for the ten-minute selection session. A successful
confirmation consumes the session and stores only repository metadata. Removing
a member also removes that member's unfinished sessions. A signed
`installation.deleted`, `installation.suspend` or
`installation_repositories.removed` delivery marks affected repositories for
reauthorization. The delivery ID and update are committed together.
