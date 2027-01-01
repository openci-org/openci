# Cloud billing

## Enable deliberately

A new installation uses `private.billing_settings.mode = 'self_hosted'`. No
Stripe key, callback, payment or usage ledger is needed. The Dashboard hides
billing by default. A missing configuration row blocks admission. Changing to a
free mode cannot grant access to teams with billing accounts.

For a rehearsal on an isolated deployment use `mode='shadow'`. It records
observations but never contacts Stripe. Do not mix shadow and live results.
Before enabling Cloud, stop admissions, drain active builds and reconcile the
old system's last charged interval. Use a separate Stripe sandbox and database
for `test`. The billing handler rejects a Stripe key from a different mode.

- Give the Dashboard API a dedicated database login with
  `grant genuineci_billing to <billing_login> with inherit false`. Set
  `BILLING_DB_URL` for that login. Keep `SUPABASE_URL` and `SUPABASE_ANON_KEY`
  configured for Auth. Keep Stripe keys away from VMs.
- Set `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`,
  `STRIPE_PORTAL_CONFIGURATION_ID` and `BILLING_DASHBOARD_ORIGIN` (HTTPS
  origin). Enable Portal invoice history and payment method updates. Disable
  public login and subscription changes. Any subscription cancellation must be
  at period end without proration.
- Route POST and OPTIONS for `/functions/v1/billing` via Kong. Deliver signed
  Stripe events to POST `/functions/v1/billing/webhook`. Subscribe to
  `checkout.session.completed`, `checkout.session.expired`, `customer.updated`,
  `customer.deleted` and `payment_method.detached`. Keep
  `/functions/v1/billing/verify` on the private Compose network only.
- Build the Cloud Web Dashboard with Supabase client settings and
  `--dart-define=GENUINECI_CLOUD_BILLING=true`. The server enforces admission
  independently. The Stripe return link only selects a visible team.

For the sandbox, a trusted operator can run the following after deploying the
billing worker. Production requires a separate, deliberate switch to `live`
after customer and consent records have been reconciled.

```sql
update private.billing_settings set mode='test',
  verify_url='http://dashboard-api:9000/functions/v1/billing/verify'
  where singleton;
```

Each verified member can register a card through Checkout setup mode and use the
Customer Portal. The handler checks the customer's team metadata, the setup
intent and the attached default card. No card number enters the Dashboard or
database. Approval lasts at most 30 seconds and only covers already queued jobs.
A short-lived pg_net callback rechecks the card for waiting teams. An
unavailable Stripe API leaves those jobs queued. The Dashboard can also refresh
eligibility. If customer creation lost its response more than 23 hours ago,
match the Stripe Customer by team metadata and creation key manually before
retrying. Do not create another Customer. A team with a billing account cannot
be deleted until an operator checks any open sessions, subscriptions and unpaid
balances, settles and archives the account. Deletion of an active Cloud account
is intentionally blocked.

## Bring over Firebase Customers

Keep admissions paused and drain old and new jobs. Use the isolated Stripe
sandbox for rehearsal. Before committing a production import, reconcile the old
ledger, outstanding sessions, charges and credits. For a mid-month switch,
combine the old and new measured usage before rounding. Importing job history
does not carry over usage or close an invoice.

1. Match the project, original team ID and target team UUID against
   `private.firebase_teams`. For the existing OpenCI team the operator uses the
   restricted `genuineci_admin.legacy_jobs` ledger instead. The consenting
   Firebase UID must map to a verified, active member in
   `private.firebase_users`.
2. Review the original `BillingCardSetup` in state `registered`. Verify mode,
   Customer, completed setup Checkout, off-session consent, original consent
   time and terms `ci-jpy1-tax-included-monthly-v1`. Check the Customer's
   `metadata.team_id` and Checkout reference against the source team, and
   `metadata.postpaid_card_session` against the recorded session. Check the
   current default card with Stripe. Hold discrepancies for review. Never
   replace a Customer or replay an old SetupIntent.
3. Use an operator connection and bound parameters. Keep statement and parameter
   logging off. In one transaction per reviewed batch, call
   `private.import_firebase_billing(project, source_team_id, team_uuid, firebase_uid, customer_id, session_id, consent_at, terms, mode)`
   with the original timestamp and mode (`test` or `live`). Roll back the first
   pass. An identical import is safe to repeat. Conflicting bindings fail. A
   committed account blocks free admission even in self-hosted mode.
4. Confirm every binding before switching the whole host to Cloud mode. The
   import records consent with `verified_at` unset. Check the member's billing
   status against Stripe before resuming CI. The verifier reads the original
   ownership and Checkout evidence and checks the current card. The Portal
   returns to the new team UUID. There is no automatic charge.

For a verified **expired** Checkout, pass the same original evidence and the
additional final argument `p_expired => true`. Confirm the session expired in
Stripe and in Firebase. This reserves the existing Customer without carrying
over consent, an active session or any admission. A member must explicitly
accept the current terms. The handler verifies the old Checkout is expired
before starting another setup for that Customer. Hold pending or ambiguous
sessions until reconciliation.

## Transfer current-month usage

1. Drain both systems. Verify the current Japan month is still open on both
   sides. Export every page of `GetTeamMonthlyUsage` and reconcile with
   `BillingExecution`, postpaid periods, successful `prepare_vm` timestamps, job
   runner selection and the original consent. Record credits separately. Exclude
   zero-duration runs from the transfer and reconcile their count. Hold
   incomplete observations and conflicting or overlapping evidence for manual
   review. Do not close or collect the same usage in Firebase.
2. With bound parameters, call
   `private.import_firebase_usage(project, team_uuid, mode, month, execution)`
   for each reviewed run. Use the first day of the current Japan month. Supply
   the original `teamId`, `jobId`, `runId`, `periodType`, `runsOn`, `outcome`,
   `startedAtMs`, `observedAtMs`, `finishedAtMs`, `vmReadyAt` (ISO with zone),
   `measuredMillis`, and the booleans `measurementIncomplete` and
   `statementClosed` in a JSON object. Both booleans must be false. The operator
   must confirm these facts with the source before passing them. Only reviewed,
   mapped postpaid jobs qualify. The default preview returns `ready` or
   `existing` without writing.
3. Rehearse the whole approved batch in a transaction with `p_apply => true` and
   roll back. Compare the imported run count and exact milliseconds per runner
   against the source. After approval repeat in a fresh transaction, reconcile
   the same totals and commit. A run spanning month start contributes only its
   current-month overlap. Native and transferred measurements are rounded
   together. An exact replay returns `existing`. Changed evidence fails. This
   operation never closes a statement, creates an invoice or contacts Stripe.

## Close a month

Follow the [previous monthly policy](../../firebase/functions/BILLING.md). The
first step after VM readiness starts the clock. Heartbeats and completed steps
advance it. Failed VM preparation costs zero. A lost VM contributes through its
last observation. Calendar boundaries use Asia/Tokyo. Round up the total Linux
and macOS minutes separately. Charge JPY 0.1 and JPY 1 per minute respectively,
tax included, round the sum down and subtract credits. The operator can apply
the agreed exchange rate for a USD statement.

For example, inspect a completed shadow month with an operator connection. Use
the first of the month. Credit references and closure are idempotent.

```sql
select * from private.billing_total(:'team','shadow',:'month');
select * from private.billing_lines(:'team','shadow',:'month');
select * from private.close_billing_month(:'team','shadow',:'month');
```

Record approved credits before closing with
`private.record_billing_credit(team,mode,month,reference,amount_jpy)`. For USD
pass the additional `'USD', jpy_per_usd, rate_date` arguments to
`close_billing_month`. Never collect a shadow statement or a zero balance. For a
closed Cloud statement, inspect its existing invoice ID first. Compare a Stripe
draft with the saved Customer, currency and amount. Link it once with
`private.link_billing_invoice(team,mode,month,invoice_id,customer_id,currency,amount_minor)`
before issuing it manually. A different draft cannot replace it. Verify the
payment outcome in Stripe. No SQL or Edge code creates or pays invoices.
