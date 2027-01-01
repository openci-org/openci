import { equal, ok, rejects } from "node:assert/strict";
import { database } from "../../functions/_shared/database.ts";
import { handle } from "../../functions/billing/index.ts";
import { terms } from "../../functions/billing/cards.ts";
import Stripe from "stripe";

function localDb() {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  return database();
}

Deno.test("self-hosted CI is free and blocked Cloud jobs cannot take a VM", async () => {
  const db = localDb(), rollback = new Error("discard");
  try {
    await rejects(
      db.begin(async (tx) => {
        const team = crypto.randomUUID(), other = crypto.randomUUID();
        const [state] =
          await tx`select from private.build_dispatch where worker_url is null and not exists(select from private.build_requests)`;
        ok(state);
        await tx`insert into public.teams(id,name) values(${team},'Test'),(${other},'Other')`;
        async function queue(t: string) {
          const [row] =
            await tx`select private.enqueue_build(${t},'[["dart","test"]]') id`;
          return row.id;
        }
        async function claim() {
          const [wake] =
            await tx`update private.build_dispatch set wake_token=gen_random_uuid(),
            wake_until=now()+interval '30 seconds' returning wake_token`;
          await tx`set local role genuineci_build_worker`;
          const [r] =
            await tx`select * from private.claim_build(${wake.wake_token})`;
          await tx`reset role`;
          return r;
        }
        async function finish(job: string) {
          const [r] =
            await tx`delete from private.build_requests where job_id=${job} returning *`;
          await tx`select pgmq.delete('genuineci_builds',${r.message_id}::bigint)`;
          await tx`update public.build_runs set finished_at=now(),status='succeeded' where id=${r.run_id}`;
          await tx`update public.build_jobs set finished_at=now(),status='succeeded' where id=${job}`;
        }
        const free = await queue(team);
        equal((await claim()).job_id, free);
        await finish(free);
        equal(
          (await tx`select from private.billing_runs where job_id=${free}`)
            .length,
          0,
        );
        await tx`update private.billing_settings set mode='test',verify_url='http://invalid.test'`;
        const waiting = await queue(team), allowed = await queue(other);
        equal(await claim(), undefined);
        await tx`insert into private.billing_accounts(team_id,mode,customer_id,session_id,consent_by,consent_at,terms,registered,verified_at)
        values(${other},'test','cus_test','cs_test',gen_random_uuid(),now(),${terms},true,now()-interval '1 hour')`;
        equal(await claim(), undefined);
        await tx`update private.billing_accounts set verified_at=now() where team_id=${other}`;
        const run = await claim();
        equal(run.job_id, allowed);
        const [unstarted] =
          await tx`select * from private.billing_runs where job_id=${allowed}`;
        equal(unstarted.started_at, null);
        await tx`insert into public.build_steps(team_id,run_id,position) values(${other},${run.run_id},1)`;
        await tx`update private.build_requests set heartbeat_at=now()+interval '3 seconds' where run_id=${run.run_id}`;
        await tx`update public.build_steps set exit_code=0,status='succeeded',finished_at=now()+interval '4 seconds' where run_id=${run.run_id}`;
        await tx`update private.build_requests set heartbeat_at=now()+interval '10 seconds' where run_id=${run.run_id}`;
        await finish(allowed);
        const [usage] =
          await tx`select extract(epoch from observed_at-started_at)::int seconds,outcome from private.billing_runs where run_id=${run.run_id}`;
        equal(usage.seconds, 4);
        equal(usage.outcome, "succeeded");
        equal(await claim(), undefined);
        await tx`update public.build_jobs set status='cancelled' where id=${waiting}`;
        equal(await claim(), undefined);
        equal(
          (await tx`select from private.build_requests where job_id=${waiting}`)
            .length,
          0,
        );
        throw rollback;
      }),
      (e) => e === rollback,
    );
  } finally {
    await db.end();
  }
});

Deno.test("Tokyo usage splits months, rounds each platform once and freezes one invoice", async () => {
  const db = localDb(), rollback = new Error("discard");
  const team = crypto.randomUUID();
  try {
    await rejects(
      db.begin(async (tx) => {
        await tx`insert into private.billing_accounts(team_id,mode,customer_id) values(${team},'test','cus_usage')`;
        async function run(
          machine: string,
          at: string,
          seconds: number,
          mode = "test",
        ) {
          await tx`insert into private.billing_runs(run_id,team_id,job_id,mode,machine,started_at,observed_at,outcome)
        values(gen_random_uuid(),${team},gen_random_uuid(),${mode},${machine},${at}::timestamptz,
        ${at}::timestamptz+${seconds}::integer*interval '1 second','succeeded')`;
        }
        await run("linux-medium", "2024-03-01T00:00:00Z", 6000);
        await run("linux-large", "2024-03-02T00:00:00Z", 5940);
        await run("macos-latest", "2024-03-31T14:59:30Z", 120);
        await run("macos-latest", "2024-03-01T00:00:00Z", 29);
        await run("macos-latest", "2024-03-01T00:00:00Z", 300, "shadow");
        const [april] =
          await tx`select * from private.billing_total(${team},'test','2024-04-01')`;
        equal(april.mac_minutes, "2");
        for (
          let i = 0;
          i < 2;
          i++
        ) {
          await tx`select private.record_billing_credit(${team},'test','2024-03-01','waive',1)`;
        }
        const close = () =>
          tx`select * from private.close_billing_month(${team},'test','2024-03-01')`;
        await tx`update private.billing_runs set outcome=null where team_id=${team} and machine='linux-medium'`;
        await rejects(tx.savepoint(close), /Unsettled execution/);
        await tx`update private.billing_runs set outcome='failed' where team_id=${team} and machine='linux-medium'`;
        const [statement] = await close();
        equal(statement.linux_minutes, "199");
        equal(statement.mac_minutes, "1");
        equal(statement.amount_minor, "19");
        for (
          let i = 0;
          i < 2;
          i++
        ) {
          await tx`select private.link_billing_invoice(${team},'test','2024-03-01','in_1','cus_usage','JPY',19)`;
        }
        equal((await close())[0].invoice_id, "in_1");
        await rejects(
          tx.savepoint((t) =>
            t`select private.link_billing_invoice(${team},'test','2024-03-01','in_2','cus_usage','JPY',19)`
          ),
        );
        await rejects(
          tx.savepoint((t) =>
            t`select private.record_billing_credit(${team},'test','2024-03-01','late',12)`
          ),
        );
        await rejects(
          tx.savepoint((t) =>
            t`select private.close_billing_month(${team},'test',current_date)`
          ),
        );
        const [usd] =
          await tx`select * from private.close_billing_month(${team},'test','2024-04-01','USD',80,'2024-04-30')`;
        equal(usd.amount_minor, "3");
        await tx`set local role genuineci_billing`;
        await rejects(
          tx.savepoint((t) => t`select * from private.billing_statements`),
          { code: "42501" },
        );
        await rejects(
          tx.savepoint((t) =>
            t`select private.close_billing_month(${team},'test','2024-04-01')`
          ),
          { code: "42501" },
        );
        await tx`set local role authenticated`;
        await rejects(
          tx.savepoint((t) => t`select * from private.billing_accounts`),
          { code: "42501" },
        );
        throw rollback;
      }),
      (e) => e === rollback,
    );
  } finally {
    await db.end();
  }
});

Deno.test("only members can register, reconcile signed card setup and admit jobs with a fresh check", async () => {
  const sql = localDb(), rollback = new Error("discard");
  const team = crypto.randomUUID(),
    user = crypto.randomUUID(),
    other = crypto.randomUUID();
  const original = globalThis.fetch;
  const env = {
    SUPABASE_URL: "https://auth.test",
    SUPABASE_ANON_KEY: "fixture",
    STRIPE_SECRET_KEY: "sk_test_fixture",
    BILLING_DASHBOARD_ORIGIN: "https://dashboard.test",
    STRIPE_WEBHOOK_SECRET: "whsec_fixture",
  };
  const saved = new Map(Object.keys(env).map((k) => [k, Deno.env.get(k)]));
  for (const [k, v] of Object.entries(env)) Deno.env.set(k, v);
  const session = {
    id: "cs_test_setup",
    status: "open",
    mode: "setup",
    livemode: false,
    customer: "cus_1",
    client_reference_id: team,
    metadata: { team_id: team, card_terms: terms },
    url: "https://checkout.stripe.com/c/pay/test",
    setup_intent: "seti_1",
  };
  const customer = {
    id: "cus_1",
    livemode: false,
    metadata: { team_id: team, postpaid_card_session: "" },
    invoice_settings: { default_payment_method: "" },
  };
  const card = {
    id: "pm_1",
    type: "card",
    customer: customer.id,
    livemode: false,
  };
  let updates = 0, auth = user;
  globalThis.fetch = (input, init) => {
    const url = new URL(String(input));
    if (url.origin === "https://auth.test") {
      return Promise.resolve(Response.json({ id: auth }));
    }
    equal(url.origin, "https://api.stripe.com");
    let result: unknown;
    switch (url.pathname) {
      case "/v1/customers":
        result = customer;
        break;
      case "/v1/customers/cus_1":
        if (init?.method === "POST") {
          updates++;
          customer.invoice_settings.default_payment_method = card.id;
          customer.metadata.postpaid_card_session = session.id;
        }
        result = customer;
        break;
      case "/v1/checkout/sessions":
      case "/v1/checkout/sessions/cs_test_setup":
        result = session;
        break;
      case "/v1/setup_intents/seti_1":
        result = {
          id: "seti_1",
          customer: "cus_1",
          livemode: false,
          usage: "off_session",
          status: "succeeded",
          payment_method: card,
        };
        break;
      case "/v1/payment_methods/pm_1":
        result = card;
        break;
      default:
        throw new Error("Unexpected Stripe request");
    }
    return Promise.resolve(Response.json(result));
  };
  try {
    await rejects(
      sql.begin(async (tx) => {
        await tx`insert into auth.users(id) values(${user})`;
        await tx`insert into public.teams(id,name) values(${team},'Billing')`;
        await tx`insert into public.team_members(team_id,user_id) values(${team},${user})`;
        // Savepoints keep even the deployment flag changes invisible to other tests.
        const db = Object.assign(tx, {
          begin: tx.savepoint,
        }) as unknown as ReturnType<typeof database>;
        async function post(action: string, termsVersion?: string) {
          return await handle(
            new Request("https://api.test/functions/v1/billing", {
              method: "POST",
              headers: { authorization: "Bearer user" },
              body: JSON.stringify({ action, termsVersion, teamId: team }),
            }),
            db,
          );
        }
        await tx`set local role genuineci_billing`;
        equal((await (await post("status")).json()).billingEnabled, false);
        equal((await post("setupCard", terms)).status, 403);
        await tx`reset role`;
        await tx`update private.billing_settings set mode='test',verify_url='http://invalid.test'`;
        await tx`set local role genuineci_billing`;
        auth = other;
        equal((await post("setupCard", terms)).status, 403);
        auth = user;
        equal((await post("setupCard")).status, 400);
        const response = await post("setupCard", terms);
        equal(response.status, 200);
        equal((await response.json()).url, session.url);
        equal((await (await post("setupCard", terms)).json()).url, session.url);
        equal((await (await post("status")).json()).canStartCi, false);
        session.status = "complete";
        const payload = JSON.stringify({
          id: "evt_fixture",
          type: "checkout.session.completed",
          livemode: false,
          data: { object: session },
        });
        const signature = await new Stripe(env.STRIPE_SECRET_KEY).webhooks
          .generateTestHeaderStringAsync({
            payload,
            secret: env.STRIPE_WEBHOOK_SECRET,
            cryptoProvider: Stripe.createSubtleCryptoProvider(),
          });
        const receive = (sig: string) =>
          handle(
            new Request("https://api.test/functions/v1/billing/webhook", {
              method: "POST",
              headers: { "stripe-signature": sig },
              body: payload,
            }),
            db,
          );
        equal((await receive("bad")).status, 400);
        equal((await receive(signature)).status, 204);
        equal((await receive(signature)).status, 204);
        equal(updates, 1);
        const status = await (await post("status")).json();
        equal(status.canStartCi, true);
        equal(status.monthlyUsage.amountJpyTaxIncluded, "0");
        const token = crypto.randomUUID();
        const verify = () =>
          handle(
            new Request("https://api.test/functions/v1/billing/verify", {
              method: "POST",
              headers: { authorization: "Bearer " + token },
            }),
            db,
          );
        await tx`update private.billing_accounts set verify_token=${token},
       verify_until=now()+interval '30 seconds' where team_id=${team}`;
        customer.invoice_settings.default_payment_method = "";
        equal((await verify()).status, 204);
        equal((await verify()).status, 401);
        equal((await (await post("status")).json()).canStartCi, false);
        equal(updates, 1);
        Deno.env.set("STRIPE_SECRET_KEY", "sk_live_incompatible");
        equal((await post("status")).status, 503);
        throw rollback;
      }),
      (e) => e === rollback,
    );
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
    await sql.end();
  }
});

Deno.test("Firebase card import keeps Stripe ownership and requires a fresh read", async () => {
  const sql = localDb(), rollback = new Error("discard");
  const team = crypto.randomUUID(), user = crypto.randomUUID();
  const source = "firebase-" + crypto.randomUUID();
  const session = {
    id: "cs_test_import",
    mode: "setup",
    status: "complete",
    livemode: false,
    client_reference_id: source,
    customer: "cus_import",
    metadata: { team_id: source, card_terms: terms },
  };
  const customer = {
    id: session.customer,
    livemode: false,
    metadata: { team_id: source, postpaid_card_session: session.id },
    invoice_settings: { default_payment_method: "pm_changed" },
  };
  const original = globalThis.fetch;
  const env = {
    SUPABASE_URL: "https://auth.test",
    SUPABASE_ANON_KEY: "fixture",
    STRIPE_SECRET_KEY: "sk_test_fixture",
    BILLING_DASHBOARD_ORIGIN: "https://dashboard.test",
  };
  const saved = new Map(Object.keys(env).map((k) => [k, Deno.env.get(k)]));
  for (const [k, v] of Object.entries(env)) Deno.env.set(k, v);
  let writes = 0;
  globalThis.fetch = (input, init) => {
    const url = new URL(String(input));
    if (url.origin === "https://auth.test") {
      return Promise.resolve(Response.json({ id: user }));
    }
    if (init?.method !== "GET") writes++;
    equal(url.origin, "https://api.stripe.com");
    switch (url.pathname) {
      case "/v1/customers/cus_import":
        return Promise.resolve(Response.json(customer));
      case "/v1/checkout/sessions/cs_test_import":
        return Promise.resolve(Response.json(session));
      case "/v1/checkout/sessions": {
        const body = new URLSearchParams(String(init?.body));
        equal(body.get("customer"), customer.id);
        equal(body.get("client_reference_id"), source);
        equal(body.get("metadata[team_id]"), source);
        equal(
          new URL(body.get("success_url")!).searchParams.get("billing"),
          team,
        );
        return Promise.resolve(Response.json({
          ...session,
          id: "cs_test_new",
          status: "open",
          url: "https://checkout.stripe.com/c/pay/new",
        }));
      }
      case "/v1/payment_methods/pm_changed":
        return Promise.resolve(Response.json({
          id: "pm_changed",
          customer: customer.id,
          livemode: false,
          type: "card",
        }));
      default:
        throw new Error("Unexpected Stripe request");
    }
  };
  try {
    await rejects(
      sql.begin(async (tx) => {
        await tx`insert into auth.users(id,email_confirmed_at) values(${user},now())`;
        await tx`insert into public.teams(id,name) values(${team},'Import')`;
        await tx`insert into public.team_members(team_id,user_id) values(${team},${user})`;
        await tx`insert into private.firebase_users(project,firebase_uid,user_id) values('fixture',${user},${user})`;
        const importCard = (
          t: typeof tx,
          owner = source,
          version = terms,
          consent: string = user,
          id = session.id,
          expired = false,
        ) =>
          t`select private.import_firebase_billing('fixture',${owner},${team},${consent},
          ${customer.id},${id},now(),${version},'test',${expired})`;
        await rejects(
          tx.savepoint((t) => importCard(t)),
          /Unverified Firebase team/,
        );
        // A pre-existing team may have only an operator-reviewed job ledger.
        await rejects(
          tx.savepoint(async (t) => {
            await t`create schema if not exists genuineci_admin`;
            await t`create table genuineci_admin.legacy_jobs(project text,source_team_id text,team_id uuid)`;
            await t`insert into genuineci_admin.legacy_jobs values('fixture',${source},${team})`;
            await importCard(t);
            await t`insert into genuineci_admin.legacy_jobs values('fixture','other',${team})`;
            await rejects(
              t.savepoint((s) => importCard(s)),
              /Unverified Firebase team/,
            );
            throw rollback;
          }),
          (e) => e === rollback,
        );
        await tx`insert into private.firebase_teams(project,firebase_team_id,team_id,manifest_digest)
        values('fixture',${source},${team},repeat('a',64))`;
        await rejects(
          tx.savepoint((t) => importCard(t, team)),
          /Unverified Firebase team/,
        );
        await rejects(
          tx.savepoint((t) => importCard(t, source, "old")),
          /Invalid Firebase/,
        );
        await rejects(
          tx.savepoint((t) => importCard(t, source, terms, "unknown")),
          /Unverified consent/,
        );
        await tx`set local role genuineci_billing`;
        await rejects(tx.savepoint((t) => importCard(t)), { code: "42501" });
        await rejects(
          tx.savepoint((t) =>
            t`insert into private.billing_accounts(team_id,mode,firebase_team_id)
        values(${team},'test',${source})`
          ),
          { code: "42501" },
        );
        await tx`reset role`;
        // An expired checkout reserves the original customer without importing
        // consent. Only a new member action may start a replacement session.
        await rejects(
          tx.savepoint(async (t) => {
            await importCard(t, source, terms, user, session.id, true);
            await t`update private.billing_settings set mode='test',verify_url='http://invalid.test'`;
            await t`set local role genuineci_billing`;
            const db = Object.assign(t, {
              begin: t.savepoint,
            }) as unknown as ReturnType<typeof database>;
            const setup = async (termsVersion?: string) =>
              (await handle(
                new Request("https://api.test/functions/v1/billing", {
                  method: "POST",
                  headers: { authorization: "Bearer user" },
                  body: JSON.stringify({
                    teamId: team,
                    action: "setupCard",
                    termsVersion,
                  }),
                }),
                db,
              )).status;
            equal(
              (await t`select from private.billing_accounts where team_id=${team}
            and session_id is null and consent_at is null and not registered`)
                .length,
              1,
            );
            equal(await setup(), 400);
            equal(await setup(terms), 503);
            equal(writes, 0);
            session.status = "expired";
            equal(await setup(terms), 200);
            equal(writes, 1);
            equal(
              (await t`select from private.billing_accounts where team_id=${team}
            and session_id='cs_test_new' and consent_by=${user} and verified_at is null
            and not registered`).length,
              1,
            );
            throw rollback;
          }),
          (e) => e === rollback,
        );
        writes = 0;
        session.status = "complete";
        await importCard(tx);
        await importCard(tx);
        await rejects(
          tx.savepoint((t) =>
            importCard(t, source, terms, user, "cs_test_changed")
          ),
          /Conflicting Stripe/,
        );
        await tx`update private.billing_settings set mode='test',verify_url='http://invalid.test'`;
        const eligible = async () =>
          (await tx`select private.billing_admitted(${team},now()) is true ok`)[
            0
          ].ok;
        equal(await eligible(), false);
        const token = crypto.randomUUID();
        await tx`update private.billing_accounts set verify_token=${token},verify_until=now()+interval '30 seconds' where team_id=${team}`;
        await tx`set local role genuineci_billing`;
        await rejects(
          tx.savepoint((t) =>
            t`update private.billing_accounts set customer_id='cus_other' where team_id=${team}`
          ),
          /Immutable/,
        );
        const db = Object.assign(tx, {
          begin: tx.savepoint,
        }) as unknown as ReturnType<typeof database>;
        const verify = async () =>
          (await handle(
            new Request("https://api.test/functions/v1/billing/verify", {
              method: "POST",
              headers: { authorization: "Bearer " + token },
            }),
            db,
          )).status;
        customer.metadata.team_id = team;
        equal(await verify(), 503);
        customer.metadata.team_id = source;
        session.client_reference_id = team;
        equal(await verify(), 503);
        session.client_reference_id = source;
        customer.metadata.postpaid_card_session = "cs_test_other";
        equal(await verify(), 503);
        customer.metadata.postpaid_card_session = session.id;
        equal(await verify(), 204);
        equal(writes, 0);
        await tx`reset role`;
        equal(await eligible(), true);
        throw rollback;
      }),
      (e) => e === rollback,
    );
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
    await sql.end();
  }
});

Deno.test("approved postpaid intervals enter only this Tokyo month, exactly once", async () => {
  const sql = localDb(), rollback = new Error("discard");
  const team = crypto.randomUUID(), job = crypto.randomUUID();
  try {
    await rejects(
      sql.begin(async (tx) => {
        const [bounds] =
          await tx`select to_char(now() at time zone 'Asia/Tokyo','YYYY-MM-01') as month,
        (extract(epoch from date_trunc('month',now(),'Asia/Tokyo'))*1000)::bigint as start`;
        const start = Number(bounds.start);
        const row = {
          teamId: "source",
          jobId: "job",
          runId: "run",
          periodType: "postpaid",
          outcome: "success",
          runsOn: "macos-latest",
          statementClosed: false,
          measurementIncomplete: false,
          startedAtMs: start - 3000,
          vmReadyAt: new Date(start - 1000).toISOString(),
          observedAtMs: start + 1,
          finishedAtMs: start + 1,
          measuredMillis: 1,
        };
        const transfer = async (
          t: typeof tx,
          delta: Record<string, unknown> = {},
          month = bounds.month,
          apply = true,
        ) =>
          (await t`select private.import_firebase_usage('fixture',${team},'test',${month},
          ${t.json({ ...row, ...delta } as typeof row)},${apply}) as result`)[0]
            .result;
        await tx`insert into private.firebase_teams(project,firebase_team_id,team_id,manifest_digest)
        values('fixture','source',${team},repeat('b',64))`;
        await tx`insert into private.firebase_jobs values('fixture','job',${job},${team})`;
        await rejects(tx.savepoint((t) => transfer(t)), /Unverified postpaid/);
        await tx`insert into private.billing_accounts(team_id,mode,customer_id,session_id,
        consent_by,consent_at,terms,registered,firebase_team_id)
        values(${team},'test','cus_old','cs_test_old',gen_random_uuid(),now()-interval '2 months',${terms},true,'source')`;
        await tx`set local role genuineci_billing`;
        await rejects(tx.savepoint((t) => transfer(t)), { code: "42501" });
        await tx`reset role`;
        await rejects(
          tx.savepoint(async (t) => {
            await t`create schema if not exists genuineci_admin`;
            await t`create table genuineci_admin.legacy_jobs(
            project text,source_team_id text,team_id uuid,source_id text,job_id uuid)`;
            await t`insert into genuineci_admin.legacy_jobs values('fixture','source',${team},'job',${job})`;
            await rejects(t.savepoint((s) => transfer(s)), /Ambiguous/);
            await t`delete from private.firebase_jobs where team_id=${team}`;
            await t`delete from private.firebase_teams where team_id=${team}`;
            equal(await transfer(t), "imported");
            await t`insert into genuineci_admin.legacy_jobs values('fixture','other',${team},'other',gen_random_uuid())`;
            await rejects(t.savepoint((s) => transfer(s)), /Ambiguous/);
            throw rollback;
          }),
          (e) => e === rollback,
        );
        await rejects(
          tx.savepoint((t) => transfer(t, { teamId: "other" })),
          /Unverified postpaid/,
        );
        await rejects(
          tx.savepoint((t) => transfer(t, {}, "2020-01-01")),
          /Incomplete/,
        );
        for (
          const delta of [
            { measurementIncomplete: true },
            { measurementIncomplete: null },
            { vmReadyAt: null },
            { statementClosed: true },
            { periodType: "trial" },
            { measuredMillis: 2 },
            { finishedAtMs: null },
            { outcome: "abandoned" },
            { runsOn: null },
          ]
        ) {
          await rejects(tx.savepoint((t) => transfer(t, delta)), /Incomplete/);
        }
        equal(await transfer(tx, {}, bounds.month, false), "ready");
        equal(
          (await tx`select from private.billing_runs where team_id=${team}`)
            .length,
          0,
        );
        equal(await transfer(tx), "imported");
        equal(await transfer(tx), "existing");
        await rejects(
          tx.savepoint((t) => transfer(t, { runsOn: "linux-medium" })),
          /Changed usage/,
        );
        await rejects(
          tx.savepoint((t) => transfer(t, { runId: "duplicate" })),
          /Overlapping/,
        );
        const [usage] =
          await tx`select * from private.billing_lines(${team},'test',${bounds.month})`;
        equal(usage.milliseconds, "1");
        equal(usage.started_at.getTime(), start);
        equal(usage.job_id, job);
        await tx`insert into private.billing_runs(run_id,job_id,team_id,mode,machine,started_at,observed_at,outcome,incomplete)
        values(gen_random_uuid(),gen_random_uuid(),${team},'test','macos-latest',
          to_timestamp(${start}::numeric/1000)+interval '1 second',
          to_timestamp(${start}::numeric/1000)+interval '60 seconds','succeeded',true)`;
        await rejects(tx.savepoint((t) => transfer(t)), /unsettled target/);
        await tx`update private.billing_runs set incomplete=false where team_id=${team}`;
        const [totals] =
          await tx`select * from private.billing_total(${team},'test',${bounds.month})`;
        equal(totals.mac_minutes, "1");
        equal(totals.amount_jpy, "1");
        await tx`insert into private.billing_statements(team_id,mode,month,linux_minutes,mac_minutes,
        credit_jpy,amount_jpy,currency,amount_minor) values(${team},'test',${bounds.month},0,1,0,1,'JPY',1)`;
        await rejects(tx.savepoint((t) => transfer(t)), /Closed statement/);
        throw rollback;
      }),
      (e) => e === rollback,
    );
  } finally {
    await sql.end();
  }
});
