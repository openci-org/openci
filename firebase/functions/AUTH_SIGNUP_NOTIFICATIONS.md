# Firebase Auth signup notifications

`notifyAuthUserCreatedV2` sends a Slack notification after Firebase Auth creates a
user. It includes the name and email when present, provider IDs, creation time
(UTC), and Firebase UID. Values use bounded plain-text fields so names cannot
create Slack mentions or links. No profile, email, webhook URL, or Slack response
body is written to application logs.

The [second-generation Auth trigger](https://firebase.google.com/docs/functions/auth-events)
uses `onUserCreated` (Preview). Its global Eventarc trigger delivers
`google.firebase.auth.user.v2.created` events to the Node.js 24 function in
`asia-northeast1` using `OPENCI_API_SERVICE_ACCOUNT`. It runs after account
creation and cannot block registration. Regular sign-ins and profile updates
do not send notifications.

## Setup and deployment

1. Create a [Slack incoming webhook](https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks/)
   for the intended workspace and channel. The webhook determines the channel.
2. Store its URL in the `SLACK_SIGNUP_WEBHOOK_URL` Firebase secret for
   `openci-b1b91`. Enter it at the prompt; do not put it in a command, source file,
   or PR description. The runtime identity needs Secret Accessor on this secret.
3. From `firebase/`, deploy only the signup notification function:

   ```sh
   firebase functions:secrets:set SLACK_SIGNUP_WEBHOOK_URL --project openci-b1b91
   firebase deploy --only functions:openci:notifyAuthUserCreatedV2 --project openci-b1b91
   ```

Production builds use
`openci-build@openci-b1b91.iam.gserviceaccount.com`. Verify the function's
`buildConfig.serviceAccount` if you recreate it. The Eventarc service account
must have `roles/run.invoker` on the `notifyauthusercreatedv2` Cloud Run service.
Keep the service private and check that only one signup notification trigger
is active to avoid duplicate messages.

Use a separate webhook secret in other projects to keep their notifications
separate. For a local Auth/Functions emulator smoke test, use a stub for Slack
or set the secret in the ignored `firebase/.secret.local` file to a test
channel's webhook. Only send a test notification when a live test is intended.

## Delivery behavior

Each HTTP attempt has a 10-second timeout and does not follow redirects.
Only a successful HTTP response with Slack's `ok` acknowledgement counts as
delivery. Failed attempts throw a sanitized error and Firebase retries them;
events older than 24 hours are logged as expired and acknowledged without sending.
Correct missing/revoked webhook configuration within that window to allow retry.

Delivery is at least once. A lost response after Slack accepted a message, or
Firebase redelivery, can produce a duplicate notification. There is no durable
deduplication store or backfill of users created before deployment. The Firebase
UID identifies the account when investigating duplicate messages.
