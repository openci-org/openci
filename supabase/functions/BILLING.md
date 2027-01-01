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
