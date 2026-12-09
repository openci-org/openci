import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { createRequire } from "node:module";
import { after, test } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getDataConnect } from "firebase-admin/data-connect";
import * as sdk from "@openci/billing-admin";
import { billingConfig } from "../../lib/functions/billing/config.js";
import { BillingStore } from "../../lib/functions/billing/store.js";
import { Billing } from "../../lib/functions/billing/service.js";
import { cardTermsVersion } from "../../lib/functions/billing/card_setup.js";
import { cardFixture } from "./helpers/card_setup.mjs";
import { config, intent, stripeFixture } from "../../functions/test/helpers/billing.mjs";

const host = process.env.DATA_CONNECT_EMULATOR_HOST;
assert.match(host ?? "", /^(127\.0\.0\.1|localhost):\d+$/, "Start the SQL Connect emulator first");
const service = `http://${host}/v1/projects/demo-openci/locations/asia-northeast1/services/openci-b1b91-service`;
const app = initializeApp({ projectId: "demo-openci" });
const dc = getDataConnect(sdk.connectorConfig, app);
after(() => deleteApp(app));

async function graphql(query, variables) {
  const response = await fetch(`${service}:executeGraphql`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ query, variables }),
    signal: AbortSignal.timeout(15000),
  });
  const result = await response.json();
  assert.ok(response.ok && !result.errors?.length, JSON.stringify(result));
  return result.data;
}

async function fixture(t) {
  const id = randomUUID();
  const f = { teamId: `${id}-team`, otherTeamId: `${id}-other`, userId: `${id}-user` };
  t.after(() =>
    graphql(
      `
        mutation Cleanup($ids: [String!]!) @transaction {
          team_deleteMany(where: { id: { in: $ids } })
          buildJob_deleteMany(where: { teamId: { in: $ids } })
          billingAccount_deleteMany(where: { teamId: { in: $ids } })
          billingTeamDeletion_deleteMany(where: { teamId: { in: $ids } })
        }
      `,
      { ids: [f.teamId, f.otherTeamId] },
    ),
  );
  await graphql(
    `
      mutation Seed($teamId: String!, $otherTeamId: String!, $userId: String!) @transaction {
        team_insertMany(
          data: [
            { id: $teamId, name: "Team", createdAt: 1, updatedAt: 1 }
            { id: $otherTeamId, name: "Other", createdAt: 1, updatedAt: 1 }
          ]
        )
        teamMember_insertMany(
          data: [{ teamId: $teamId, userId: $userId }, { teamId: $otherTeamId, userId: $userId }]
        )
      }
    `,
    f,
  );
  return f;
}

function context(f) {
  return sdk.getBillingContext(dc, { teamId: f.teamId, userId: f.userId }).then((r) => r.data);
}

async function customer(f) {
  const input = {
    teamId: f.teamId,
    userId: f.userId,
    idempotencyKey: randomUUID(),
    livemode: false,
    createdAt: "1",
  };
  await sdk.createBillingCustomerCreation(dc, input);
  const linked = {
    teamId: f.teamId,
    idempotencyKey: input.idempotencyKey,
    livemode: false,
    stripeCustomerId: `cus_${randomUUID()}`,
  };
  await sdk.recordBillingCustomer(dc, linked);
  return linked;
}

async function seedLegacyCheckout(f, c) {
  const row = {
    ...intent(f.teamId),
    idempotencyKey: randomUUID(),
    stripeCustomerId: c.stripeCustomerId,
    stripeCheckoutSessionId: `cs_${randomUUID()}`,
    createdAt: "2",
    openTeamId: f.teamId,
  };
  await graphql(
    `
      mutation SeedCheckout($row: BillingCheckoutCreation_Data!) {
        billingCheckoutCreation_insert(data: $row)
      }
    `,
    { row },
  );
  return row;
}

function closeInput(s) {
  return {
    teamId: s.teamId,
    idempotencyKey: s.idempotencyKey,
    stripeCustomerId: s.stripeCustomerId,
    livemode: s.livemode,
    stripeCheckoutSessionId: s.stripeCheckoutSessionId,
    closedAt: "3",
  };
}

async function period(f, overrides = {}) {
  const now = Math.floor(Date.now() / 1000);
  const input = {
    id: randomUUID(),
    teamId: f.teamId,
    planId: "postpaid",
    periodType: "postpaid",
    startsAt: String(now - 60),
    endsAt: String(now + 3600),
    allowanceSeconds: null,
    ...overrides,
  };
  await sdk.createBillingPeriod(dc, input);
  return input;
}

function deletion(f, observed = {}) {
  return {
    teamId: f.teamId,
    userId: f.userId,
    livemode: false,
    expectedCustomerCreationKey: observed.customer?.idempotencyKey ?? null,
    expectedStripeCustomerId: observed.customer?.stripeCustomerId ?? null,
    expectedStripeRevision: observed.stripe?.revision ?? null,
  };
}

async function seedJob(f, overrides = {}) {
  const job = {
    id: randomUUID(),
    teamId: f.teamId,
    status: "QUEUED",
    owner: "org",
    repo: "repo",
    workflowName: "CI",
    workflowFileName: "ci.dart",
    createdAt: "1",
    updatedAt: "1",
    ...overrides,
  };
  await graphql(
    `
      mutation Seed($job: BuildJob_Data!) {
        buildJob_insert(data: $job)
      }
    `,
    { job },
  );
  return job;
}

const novemberStart = Date.parse("2026-11-01T00:00:00+09:00");

async function seedMonthlyRuns(
  f,
  intervals,
  { runsOn, ...overrides } = {},
  anchor = novemberStart,
) {
  const p = {
    id: randomUUID(),
    teamId: f.teamId,
    startsAt: String(anchor / 1000 - 86400),
    endsAt: String(anchor / 1000 + 86400),
    planId: "postpaid",
    periodType: "postpaid",
    allowanceSeconds: null,
    ...overrides,
  };
  await graphql(
    `
      mutation Period($teamId: String!, $p: BillingPeriod_Data!) @transaction {
        billingAccount_upsert(data: { teamId: $teamId })
        billingPeriod_insert(data: $p)
      }
    `,
    { teamId: f.teamId, p },
  );
  const job = await seedJob(f, { runsOn });
  const runs = [];
  const steps = [];
  const executions = [];
  for (const [i, interval] of intervals.entries()) {
    const { start, prepEnd, prepStatus = "SUCCESS", observed, outcome = "success" } = interval;
    const id = `${job.id}-${i.toString().padStart(3, "0")}`;
    const startedAtMs = anchor + start;
    const observedAtMs = anchor + observed;
    runs.push({
      id,
      buildJobId: job.id,
      status: outcome ? "completed" : "in_progress",
      createdAt: String(Math.floor(startedAtMs / 1000)),
      updatedAt: String(Math.floor(observedAtMs / 1000)),
    });
    if (prepEnd !== undefined) {
      steps.push({
        runId: id,
        stepId: "prepare_vm",
        name: "prepare_vm",
        status: prepStatus,
        stepOrder: 0,
        createdAt: new Date(startedAtMs).toISOString(),
        updatedAt: new Date(anchor + prepEnd).toISOString(),
      });
    }
    executions.push({
      runId: id,
      jobId: job.id,
      teamId: f.teamId,
      periodId: p.id,
      workerHost: "worker",
      startedAtMs: String(startedAtMs),
      observedAtMs: String(observedAtMs),
      leaseUntilMs: String(observedAtMs + 60000),
      finishedAtMs: outcome ? String(observedAtMs) : null,
      outcome,
      measurementIncomplete: outcome === "abandoned",
    });
  }
  await graphql(
    `
      mutation SeedMeasuredRuns(
        $runs: [BuildRun_Data!]!
        $steps: [BuildStep_Data!]!
        $executions: [BillingExecution_Data!]!
      ) @transaction {
        buildRun_insertMany(data: $runs)
        buildStep_insertMany(data: $steps)
        billingExecution_insertMany(data: $executions)
      }
    `,
    { runs, steps, executions },
  );
}

test("JST monthly statement sums observed post-preparation time across attempts before rounding", async (t) => {
  const f = await fixture(t);
  const intervals = [
    { start: -65000, prepEnd: -20000, observed: 20000 },
    { start: -30000, prepEnd: 5000, observed: 25000, outcome: "failure" },
    { start: 1000, prepEnd: 10000, observed: 30000, outcome: null },
    { start: 0, observed: 10000, outcome: "abandoned" },
    { start: 0, prepEnd: 5000, prepStatus: "FAILURE", observed: 15000, outcome: "failure" },
  ];
  await seedMonthlyRuns(f, intervals);
  await seedMonthlyRuns({ teamId: f.otherTeamId }, [intervals[0]]);
  await seedMonthlyRuns(f, [intervals[0]], {
    id: `complimentary-pro:${f.teamId}:2026-11`,
    periodType: "paid",
    planId: "pro",
    allowanceSeconds: "360000",
  });
  await seedMonthlyRuns(f, [intervals[0]], { periodType: "trial", planId: "light" });
  await seedMonthlyRuns(f, [intervals[0]], {
    periodType: "paid",
    planId: "light",
    allowanceSeconds: "36000",
  });

  const statement = async (month) =>
    (await sdk.getTeamMonthlyUsage(dc, { teamId: f.teamId, month })).data.statement;
  const current = await statement("2026-11-01");
  assert.equal(current.teamId, f.teamId);
  assert.equal(current.month, "2026-11");
  assert.equal(current.runCount, "5");
  assert.deepEqual(
    current.runs.map((r) => r.measuredMillis),
    ["20000", "20000", "20000", "0", "0"],
  );
  assert.equal(current.runs[3].measurementIncomplete, true);
  assert.equal(current.runs[3].vmReadyAt, null);
  assert.equal(current.measuredMillis, "60000");
  assert.equal(current.billableMinutes, "1");
  assert.equal(current.amountJpyTaxIncluded, "1");
  assert.equal(current.amountUsdCentsTaxIncluded, null);
  assert.deepEqual(await statement("2026-11-30"), current);
  assert.equal((await statement("2026-10-01")).measuredMillis, "20000");
  const empty = await statement("2026-12-01");
  assert.deepEqual(empty.runs, []);
  assert.equal(empty.amountJpyTaxIncluded, "0");
});

test("monthly totals cover every page and convert the tax-inclusive yen total once", async (t) => {
  const f = await fixture(t);
  const interval = { start: 0, prepEnd: 500, observed: 2500 };
  await seedMonthlyRuns(f, Array(100).fill(interval));
  await seedMonthlyRuns(f, [interval]);
  const variables = { teamId: f.teamId, month: "2026-11-01", jpyPerUsd: "160.00" };
  const first = (await sdk.getTeamMonthlyUsage(dc, variables)).data.statement;
  const second = (
    await sdk.getTeamMonthlyUsage(dc, { ...variables, afterRunId: first.runs.at(-1).runId })
  ).data.statement;
  for (const page of [first, second]) {
    assert.equal(page.runCount, "101");
    assert.equal(page.measuredMillis, "202000");
    assert.equal(page.billableMinutes, "4");
    assert.equal(page.amountJpyTaxIncluded, "4");
    assert.equal(page.jpyPerUsd, "160.00");
    assert.equal(page.amountUsdCentsTaxIncluded, "3");
  }
  assert.equal(first.runs.length, 100);
  assert.equal(second.runs.length, 1);
  assert.equal(new Set([...first.runs, ...second.runs].map((r) => r.runId)).size, 101);
  for (const rate of ["0", "-1", "NaN", "1e3"]) {
    await assert.rejects(sdk.getTeamMonthlyUsage(dc, { ...variables, jpyPerUsd: rate }));
  }
});

test("Linux and macOS minutes are totaled by runner before the monthly charge is rounded down", async (t) => {
  const f = await fixture(t);
  const anchor = Date.parse("2020-04-01T00:00:00+09:00");
  const linux = { runsOn: "linux-latest" };
  const run = (milliseconds) => ({ start: 0, prepEnd: 0, observed: milliseconds });
  const vars = { teamId: f.teamId, month: "2020-04-01", jpyPerUsd: "100" };
  const usage = async () => (await sdk.getTeamMonthlyUsage(dc, vars)).data.statement;

  // Small, Medium and Large contribute to the same monthly Linux total.
  await seedMonthlyRuns(f, [run(5970000)], { runsOn: "linux-small" }, anchor);
  await seedMonthlyRuns(f, [run(2970000)], { runsOn: "linux-medium" }, anchor);
  await seedMonthlyRuns(f, [run(3000000)], { runsOn: "linux-large" }, anchor);
  const first = await usage();
  assert.equal(first.billableMinutes, "199");
  assert.equal(first.amountJpyTaxIncluded, "19");
  assert.equal(first.amountUsdCentsTaxIncluded, "19");

  await seedMonthlyRuns(f, [run(1)], linux, anchor);
  const next = await usage();
  assert.equal(next.billableMinutes, "200");
  assert.equal(next.amountJpyTaxIncluded, "20");

  // Legacy jobs and explicit macOS jobs contribute to the same minute.
  await seedMonthlyRuns(f, [run(15000)], {}, anchor);
  await seedMonthlyRuns(f, [run(15000)], { runsOn: "macos-latest" }, anchor);
  const mixed = await usage();
  assert.equal(mixed.billableMinutes, "201");
  assert.equal(mixed.amountJpyTaxIncluded, "21");
  assert.equal(mixed.amountUsdCentsTaxIncluded, "21");
  const close = { ...vars, currency: "USD", rateDate: "2020-04-30" };
  const receipt = (await sdk.closeTeamMonthlyStatement(dc, close)).data.receipt.statement;
  assert.equal(receipt.amountJpyTaxIncluded, "21");
  assert.equal(receipt.amountUsdCentsTaxIncluded, "21");
  await seedMonthlyRuns(f, [run(600000)], linux, anchor);
  assert.deepEqual(await usage(), mixed);
});

test("a positive Linux runtime with a sub-yen monthly total cannot be linked to an invoice", async (t) => {
  const f = await fixture(t);
  await seedMonthlyRuns(
    f,
    [{ start: 0, prepEnd: 0, observed: 540000 }],
    { runsOn: "linux-latest" },
    Date.parse("2020-04-01T00:00:00+09:00"),
  );
  const vars = { teamId: f.teamId, month: "2020-04-01" };
  const receipt = (await sdk.closeTeamMonthlyStatement(dc, { ...vars, currency: "JPY" })).data
    .receipt.statement;
  assert.equal(receipt.billableMinutes, "9");
  assert.equal(receipt.amountJpyTaxIncluded, "0");
  await assert.rejects(sdk.linkMonthlyStatementInvoice(dc, { ...vars, invoiceId: "in_zeroYen" }));
});

test("a monthly credit zeroes accrued charges once and leaves later usage billable", async (t) => {
  const f = await fixture(t);
  const anchor = Date.parse("2020-04-01T00:00:00+09:00");
  const run = { start: 0, prepEnd: 0, observed: 180000 };
  await seedMonthlyRuns(f, [run], {}, anchor);
  await seedMonthlyRuns({ teamId: f.otherTeamId }, [run], {}, anchor);
  await seedMonthlyRuns(f, [run], {}, Date.parse("2020-05-01T00:00:00+09:00"));
  const vars = { teamId: f.teamId, month: "2020-04-01" };
  const usage = async (overrides = {}) =>
    (await sdk.getTeamMonthlyUsage(dc, { ...vars, jpyPerUsd: "150", ...overrides })).data.statement;
  const credit = async (overrides = {}) =>
    (
      await sdk.recordMonthlyUsageCredit(dc, {
        ...vars,
        reference: "reset-1",
        amountJpy: "3",
        ...overrides,
      })
    ).data.receipt.credit;
  const before = await usage();
  const [first, retry] = await Promise.all([credit(), credit()]);
  assert.deepEqual(first, retry);
  assert.deepEqual(await usage(), {
    ...before,
    amountJpyTaxIncluded: "0",
    amountUsdCentsTaxIncluded: "0",
  });
  assert.equal((await usage({ teamId: f.otherTeamId })).amountJpyTaxIncluded, "3");
  assert.equal((await usage({ month: "2020-05-01" })).amountJpyTaxIncluded, "3");
  await credit({ month: "2020-05-01", amountJpy: "4" });
  assert.equal((await usage({ month: "2020-05-01" })).amountJpyTaxIncluded, "0");
  await assert.rejects(credit({ amountJpy: "2" }));
  await assert.rejects(credit({ reference: "negative", amountJpy: "-1" }));
  await assert.rejects(credit({ month: "2020-04-02" }));
  await assert.rejects(credit({ month: "2999-01-01" }));
  await seedMonthlyRuns(f, [run], {}, anchor);
  await credit();
  assert.equal((await usage()).amountJpyTaxIncluded, "3");
  await credit({ reference: "second-credit", amountJpy: "1" });
  const receipt = (
    await sdk.closeTeamMonthlyStatement(dc, {
      ...vars,
      currency: "USD",
      jpyPerUsd: "150",
      rateDate: "2020-04-30",
    })
  ).data.receipt.statement;
  assert.equal(receipt.amountJpyTaxIncluded, "2");
  assert.equal(receipt.amountUsdCentsTaxIncluded, "1");
  assert.equal(receipt.billableMinutes, "6");
  assert.deepEqual(await credit(), first);
  await assert.rejects(credit({ reference: "after-close" }));
  assert.equal((await usage()).amountJpyTaxIncluded, "2");
});

test("monthly close freezes all run pages and currency across concurrent closes and later writes", async (t) => {
  const f = await fixture(t);
  const anchor = Date.parse("2020-04-01T00:00:00+09:00");
  const interval = { start: 0, prepEnd: 500, observed: 2500 };
  await seedMonthlyRuns(f, Array(100).fill(interval), {}, anchor);
  await seedMonthlyRuns(f, [interval], {}, anchor);
  await seedMonthlyRuns(
    f,
    [interval],
    { periodType: "paid", planId: "pro", allowanceSeconds: "360000" },
    anchor,
  );
  const vars = {
    teamId: f.teamId,
    month: "2020-04-01",
    currency: "USD",
    jpyPerUsd: "160.00",
    rateDate: "2020-04-30",
  };
  const close = async (input = vars) => (await sdk.closeTeamMonthlyStatement(dc, input)).data;
  const [a, b] = await Promise.all([close(), close()]);
  const receipt = a.receipt.statement;
  assert.deepEqual(b.receipt.statement, receipt);
  assert.deepEqual(
    [
      receipt.runCount,
      receipt.measuredMillis,
      receipt.billableMinutes,
      receipt.amountJpyTaxIncluded,
      receipt.amountUsdCentsTaxIncluded,
    ],
    ["101", "202000", "4", "4", "3"],
  );
  assert.equal(receipt.jpyPerUsd, "160.00");
  assert.equal(receipt.rateDate, "2020-04-30");
  const firstPage = a.usage.statement;
  assert.equal(firstPage.runs.length, 100);
  const last = firstPage.runs.at(-1).runId;
  const second = await close({ ...vars, afterRunId: last, jpyPerUsd: "160" });
  assert.equal(second.usage.statement.runs.length, 1);
  assert.deepEqual(second.receipt.statement, receipt);
  await seedMonthlyRuns(f, [{ start: 0, prepEnd: 0, observed: 600000 }], {}, anchor);
  const run = firstPage.runs[0];
  await graphql(
    `
      mutation Change($id: String!, $at: Int64!) {
        billingExecution_update(key: { runId: $id }, data: { observedAtMs: $at })
      }
    `,
    { id: run.runId, at: String(anchor + 90000) },
  );
  const read = (
    await sdk.getTeamMonthlyUsage(dc, { teamId: f.teamId, month: "2020-04-12", jpyPerUsd: "100" })
  ).data.statement;
  assert.deepEqual(read, firstPage);
  assert.deepEqual((await close()).receipt.statement, receipt);
  await assert.rejects(close({ ...vars, jpyPerUsd: "155" }));
  await assert.rejects(close({ ...vars, rateDate: "2020-05-01" }));
  await assert.rejects(close({ ...vars, currency: "JPY", jpyPerUsd: null, rateDate: null }));
  const link = { teamId: f.teamId, month: vars.month, invoiceId: "in_testApril" };
  await sdk.linkMonthlyStatementInvoice(dc, link);
  await sdk.linkMonthlyStatementInvoice(dc, link);
  await assert.rejects(sdk.linkMonthlyStatementInvoice(dc, { ...link, invoiceId: "in_anyOther" }));
  const saved = (await sdk.getClosedMonthlyStatement(dc, { teamId: f.teamId, month: vars.month }))
    .data.statement;
  assert.deepEqual(saved, { ...receipt, stripeInvoiceId: link.invoiceId });
  assert.equal(
    (await sdk.getClosedMonthlyStatement(dc, { teamId: f.otherTeamId, month: vars.month })).data
      .statement,
    null,
  );
});

test("monthly close rejects active months, unsettled observations and invalid FX without partial statements", async (t) => {
  const f = await fixture(t);
  const anchor = Date.parse("2020-04-01T00:00:00+09:00");
  await seedMonthlyRuns(f, [{ start: 0, prepEnd: 500, observed: 2500, outcome: null }], {}, anchor);
  const vars = { teamId: f.teamId, month: "2020-04-01", currency: "JPY" };
  for (const input of [
    vars,
    { ...vars, month: "2020-04-02" },
    { ...vars, month: "2999-01-01" },
    { ...vars, currency: "USD" },
    { ...vars, currency: "EUR" },
    { ...vars, jpyPerUsd: "150" },
    { ...vars, currency: "USD", jpyPerUsd: "0", rateDate: "2020-04-30" },
  ])
    await assert.rejects(sdk.closeTeamMonthlyStatement(dc, input));
  assert.equal(
    (await sdk.getClosedMonthlyStatement(dc, { teamId: f.teamId, month: vars.month })).data
      .statement,
    null,
  );
  const empty = { ...vars, month: "2020-03-01" };
  const zero = (await sdk.closeTeamMonthlyStatement(dc, empty)).data.receipt.statement;
  assert.equal(zero.amountJpyTaxIncluded, "0");
  assert.equal(zero.amountUsdCentsTaxIncluded, null);
  await assert.rejects(
    sdk.linkMonthlyStatementInvoice(dc, {
      teamId: f.teamId,
      month: empty.month,
      invoiceId: "in_zero",
    }),
  );
  const current = (await sdk.getTeamMonthlyUsage(dc, { teamId: f.teamId, month: vars.month })).data
    .statement;
  await graphql(
    `
      mutation Finish($run: String!, $at: Int64!) {
        billingExecution_update(
          key: { runId: $run }
          data: { finishedAtMs: $at, outcome: "success" }
        )
      }
    `,
    { run: current.runs[0].runId, at: current.runs[0].observedAtMs },
  );
  const closed = (await sdk.closeTeamMonthlyStatement(dc, vars)).data.receipt.statement;
  assert.equal(closed.amountJpyTaxIncluded, "1");
  assert.equal(closed.amountUsdCentsTaxIncluded, null);
});

test("a crossing run observed beyond month end can close and zero USD cents cannot be invoiced", async (t) => {
  const f = await fixture(t);
  await seedMonthlyRuns(
    f,
    [{ start: -61000, prepEnd: -51000, observed: 2000, outcome: null }],
    {},
    Date.parse("2020-05-01T00:00:00+09:00"),
  );
  const vars = {
    teamId: f.teamId,
    month: "2020-04-01",
    currency: "USD",
    jpyPerUsd: "1000",
    rateDate: "2020-04-30",
  };
  const closed = (await sdk.closeTeamMonthlyStatement(dc, vars)).data.receipt.statement;
  assert.equal(closed.measuredMillis, "51000");
  assert.equal(closed.billableMinutes, "1");
  assert.equal(closed.amountUsdCentsTaxIncluded, "0");
  await assert.rejects(
    sdk.linkMonthlyStatementInvoice(dc, {
      teamId: f.teamId,
      month: vars.month,
      invoiceId: "in_zeroUsd",
    }),
  );
  const currentMonth = new Date(Date.now() + 9 * 3600000).toISOString().slice(0, 7) + "-01";
  await assert.rejects(sdk.closeTeamMonthlyStatement(dc, { ...vars, month: currentMonth }));
});

test("team billing shows the postpaid estimate for the current Japan month and rechecks membership", async (t) => {
  const f = await fixture(t);
  const april = Date.parse("2020-04-01T00:00:00+09:00");
  await seedMonthlyRuns(f, [{ start: 0, prepEnd: 30000, observed: 150001 }], {}, april);
  const store = new BillingStore(dc);
  let now = april + 200000;
  const service = new Billing(store, null, config, () => now);
  const status = () => service.execute(f.userId, { action: "status", teamId: f.teamId });
  assert.deepEqual((await status()).monthlyUsage, {
    month: "2020-04",
    billableMinutes: "3",
    amountJpyTaxIncluded: "3",
    nextInvoiceDate: "2020-05-01",
  });
  now = april - 1;
  assert.deepEqual((await status()).monthlyUsage, {
    month: "2020-03",
    billableMinutes: "0",
    amountJpyTaxIncluded: "0",
    nextInvoiceDate: "2020-04-01",
  });
  store.currentMonthlyUsage = async () => {
    throw Error("unavailable");
  };
  assert.equal((await status()).monthlyUsage, null);
  store.currentMonthlyUsage = async () => {
    await graphql("mutation Remove($id:String!) {teamMember_deleteMany(where:{teamId:{eq:$id}})}", {
      id: f.teamId,
    });
    return {
      month: "2020-04",
      billableMinutes: "3",
      amountJpyTaxIncluded: "3",
      nextInvoiceDate: "2020-05-01",
    };
  };
  await assert.rejects(status(), /forbidden/);
});

test("billing context checks membership and preserves missing billing data", async (t) => {
  const f = await fixture(t);
  assert.deepEqual(await context(f), {
    account: null,
    customer: null,
    cardSetup: null,
    stripe: null,
    checkout: null,
  });
  await assert.rejects(sdk.getBillingContext(dc, { teamId: f.teamId, userId: "outsider" }));
  const c = await customer(f);
  const p = await period(f);
  const s = await seedLegacyCheckout(f, c);
  const data = await context(f);
  assert.equal(data.customer.stripeCustomerId, c.stripeCustomerId);
  assert.equal(data.stripe, null);
  assert.equal(data.checkout.idempotencyKey, s.idempotencyKey);
  assert.equal(data.account.usageRevision, "0");
  assert.equal(
    (await sdk.getBillingPeriod(dc, { teamId: f.teamId, id: p.id })).data.period.allowanceSeconds,
    null,
  );
  await graphql(
    `
      mutation Remove($teamId: String!) {
        teamMember_deleteMany(where: { teamId: { eq: $teamId } })
      }
    `,
    { teamId: f.teamId },
  );
  await assert.rejects(context(f));
});

test("signed card webhooks resolve the matching customer and mode after team deletion", async (t) => {
  const f = await fixture(t);
  const c = await customer(f);
  assert.equal(
    (
      await sdk.getBillingCustomerByStripeId(dc, {
        stripeCustomerId: c.stripeCustomerId,
        livemode: false,
      })
    ).data.customer.teamId,
    f.teamId,
  );
  assert.equal(
    (
      await sdk.getBillingCustomerByStripeId(dc, {
        stripeCustomerId: c.stripeCustomerId,
        livemode: true,
      })
    ).data.customer,
    null,
  );
  await sdk.deleteBillingTeam(dc, deletion(f, await context(f)));
  assert.equal(
    (
      await sdk.getBillingCustomerByStripeId(dc, {
        stripeCustomerId: c.stripeCustomerId,
        livemode: false,
      })
    ).data.customer.teamId,
    f.teamId,
  );
});

test("period retry reads preserve bigint precision and never overwrite a period", async (t) => {
  const f = await fixture(t);
  const p = await period(f, { endsAt: "9007199254740993" });
  await assert.rejects(sdk.createBillingPeriod(dc, { ...p, allowanceSeconds: "1" }));
  assert.deepEqual((await sdk.getBillingPeriod(dc, { teamId: f.teamId, id: p.id })).data.period, p);
  assert.equal(
    (await sdk.getBillingPeriod(dc, { teamId: f.otherTeamId, id: p.id })).data.period,
    null,
  );
});

test("team deletion returns secret references and retains billing/build history", async (t) => {
  const f = await fixture(t);
  const c = await customer(f);
  const p = await period(f);
  const job = await seedJob(f);
  const path = `projects/demo-openci/secrets/${f.teamId}/versions/1`;
  await graphql(
    `
      mutation Secret($teamId: String!, $path: String!) {
        secretReference_insert(
          data: {
            teamId: $teamId
            name: "TOKEN"
            secretVersionPath: $path
            createdAt: 1
            updatedAt: 1
          }
        )
      }
    `,
    { teamId: f.teamId, path },
  );
  const observed = await context(f);
  await assert.rejects(sdk.deleteBillingTeam(dc, { ...deletion(f, observed), userId: "outsider" }));
  await assert.rejects(sdk.deleteBillingTeam(dc, { ...deletion(f, observed), livemode: true }));
  const result = await sdk.deleteBillingTeam(dc, deletion(f, observed));
  assert.deepEqual(result.data.cleanup.secrets, [{ secretVersionPath: path }]);
  assert.equal(result.data.team_delete.id, f.teamId);
  await assert.rejects(context(f));
  assert.equal(
    (await sdk.getBillingPeriod(dc, { teamId: f.teamId, id: p.id })).data.period.id,
    p.id,
  );
  assert.equal((await sdk.getBillingJob(dc, { id: job.id })).data.job.teamId, f.teamId);
  assert.equal(
    (
      await sdk.getBillingCustomerByStripeId(dc, {
        stripeCustomerId: c.stripeCustomerId,
        livemode: false,
      })
    ).data.customer.teamId,
    f.teamId,
  );
});

test("pending Customer creation and open Checkouts prevent team deletion", async (t) => {
  const f = await fixture(t);
  const stale = deletion(f, await context(f));
  const intent = {
    teamId: f.teamId,
    userId: f.userId,
    idempotencyKey: randomUUID(),
    livemode: false,
    createdAt: "1",
  };
  await sdk.createBillingCustomerCreation(dc, intent);
  await assert.rejects(sdk.deleteBillingTeam(dc, stale));
  await assert.rejects(sdk.deleteBillingTeam(dc, deletion(f, await context(f))));
  const c = {
    teamId: f.teamId,
    idempotencyKey: intent.idempotencyKey,
    livemode: false,
    stripeCustomerId: `cus_${randomUUID()}`,
  };
  await sdk.recordBillingCustomer(dc, c);
  await assert.rejects(sdk.deleteBillingTeam(dc, stale));
  const s = await seedLegacyCheckout(f, c);
  await assert.rejects(sdk.deleteBillingTeam(dc, deletion(f, await context(f))));
  await sdk.closeBillingCheckoutCreation(dc, closeInput(s));
  await sdk.deleteBillingTeam(dc, deletion(f, await context(f)));
});

test("old connector calls cannot start a subscription or grant an entitlement", async (t) => {
  const f = await fixture(t);
  const { teamId, stripeCustomerId, livemode } = await customer(f);
  const owner = { teamId, stripeCustomerId, livemode };
  const checkout = { ...intent(teamId), stripeCustomerId, idempotencyKey: randomUUID() };
  await assert.rejects(
    dc.executeMutation("CreateBillingCheckoutCreation", { ...checkout, userId: f.userId }),
    /Monthly plan checkout is retired/,
  );
  await assert.rejects(
    dc.executeMutation("RecordBillingCheckoutSession", {
      ...checkout,
      stripeCheckoutSessionId: "cs_old",
    }),
    /Monthly plan checkout is retired/,
  );
  assert.equal((await context(f)).checkout, null);
  // Earlier Functions record a reconciliation receipt before verifying live Stripe for deletion.
  await dc.executeMutation("InitializeBillingStripeState", owner);
  const eventId = randomUUID();
  t.after(() =>
    graphql("mutation CleanReceipt($id:String!){billingStripeEvent_delete(key:{eventId:$id})}", {
      id: eventId,
    }),
  );
  await dc.executeMutation("RecordBillingStripeEvent", {
    ...owner,
    expectedRevision: "0",
    stripeSubscriptionId: "sub_old",
    subscriptionStatus: "active",
    planId: "pro",
    cancelAtPeriodEnd: false,
    eventId,
    eventType: "invoice.paid",
    eventCreated: "1",
    processedAt: "1",
  });
  const state = (await dc.executeQuery("GetBillingStripeState", { teamId, livemode })).data
    .billingStripeState;
  assert.equal(state.subscriptionStatus, "none");
  assert.equal(state.planId, null);
  assert.equal(state.paidPeriodId, null);
  assert.equal(state.revision, "1");
  assert.equal(
    (await dc.executeQuery("GetBillingStripeEvent", { eventId })).data.billingStripeEvent.eventId,
    eventId,
  );
});

test("team deletion fences archived state changes and checks the live Stripe subscription", async (t) => {
  const f = await fixture(t);
  const customerRecord = await customer(f);
  const stale = deletion(f, await context(f));
  await graphql(
    `
      mutation Archive($teamId: String!, $customer: String!) {
        billingStripeState_insert(
          data: {
            teamId: $teamId
            stripeCustomerId: $customer
            livemode: false
            subscriptionStatus: "active"
            syncedAt: "1"
          }
        )
      }
    `,
    { teamId: f.teamId, customer: customerRecord.stripeCustomerId },
  );
  await assert.rejects(sdk.deleteBillingTeam(dc, stale));
  let subscriptionStatus = "active";
  const { stripe } = stripeFixture(({ url }) => {
    if (url.pathname === "/v1/customers/" + customerRecord.stripeCustomerId)
      return {
        id: customerRecord.stripeCustomerId,
        livemode: false,
        metadata: { team_id: f.teamId },
      };
    if (url.pathname === "/v1/subscriptions")
      return {
        data: [
          {
            id: "sub_old",
            customer: customerRecord.stripeCustomerId,
            livemode: false,
            status: subscriptionStatus,
          },
        ],
        has_more: false,
      };
  });
  const billing = new Billing(new BillingStore(dc), stripe, config);
  const remove = () => billing.execute(f.userId, { action: "deleteTeam", teamId: f.teamId });
  await assert.rejects(remove(), /subscription_exists/);
  subscriptionStatus = "canceled";
  assert.deepEqual(await remove(), { success: true });
});

test("concurrent Customer creation and deletion cannot both commit", async (t) => {
  const f = await fixture(t);
  const results = await Promise.allSettled([
    sdk.deleteBillingTeam(dc, deletion(f)),
    sdk.createBillingCustomerCreation(dc, {
      teamId: f.teamId,
      userId: f.userId,
      idempotencyKey: randomUUID(),
      livemode: false,
      createdAt: "1",
    }),
  ]);
  assert.equal(results.filter((r) => r.status === "fulfilled").length, 1);
});

test("new admissions reject old paid periods and postpaid claims without matching card consent", async (t) => {
  const f = await fixture(t);
  const postpaid = await period(f);
  const legacy = {
    ...postpaid,
    id: `complimentary-pro:${f.teamId}:old`,
    planId: "pro",
    periodType: "paid",
    allowanceSeconds: "360000",
  };
  await assert.rejects(sdk.createBillingPeriod(dc, legacy));
  await graphql("mutation Archive($p:BillingPeriod_Data!) { billingPeriod_insert(data:$p) }", {
    p: legacy,
  });
  const job = await seedJob(f);
  const claim = {
    id: randomUUID(),
    teamId: f.teamId,
    jobId: job.id,
    workerHost: "executor",
    atMs: String(Date.now()),
  };
  await assert.rejects(sdk.createBillingAdmission(dc, { ...claim, periodId: legacy.id }));
  await assert.rejects(sdk.createBillingAdmission(dc, { ...claim, periodId: postpaid.id }));
  const card = cardFixture(dc, f);
  await card.start();
  const [session] = card.sessions.values();
  await assert.rejects(
    sdk.createBillingAdmission(dc, {
      ...claim,
      periodId: postpaid.id,
      cardSessionId: session.id,
      livemode: false,
    }),
  );
  card.complete(session);
  await card.webhook(session);
  await assert.rejects(
    sdk.createBillingAdmission(dc, {
      ...claim,
      periodId: legacy.id,
      cardSessionId: session.id,
      livemode: false,
    }),
  );
  for (const [cardSessionId, livemode] of [
    ["another-session", false],
    [session.id, true],
  ])
    await assert.rejects(
      sdk.createBillingAdmission(dc, { ...claim, periodId: postpaid.id, cardSessionId, livemode }),
    );
  assert.equal((await sdk.getBillingJob(dc, { id: job.id })).data.job.status, "QUEUED");
});

test("generated SDK executes reservation, run binding, measurement and completion", async (t) => {
  const f = await fixture(t);
  const p = await period(f);
  const cardSessionId = await cardFixture(dc, f).register();
  const job = await seedJob(f);
  const atMs = String(Date.now());
  const id = randomUUID();
  const runId = randomUUID();
  const identity = { teamId: f.teamId, jobId: job.id, workerHost: "test-worker", runId };
  await sdk.createBillingAdmission(dc, {
    id,
    ...identity,
    periodId: p.id,
    atMs,
    cardSessionId,
    livemode: false,
    runId: undefined,
  });
  await sdk.bindBillingAdmissionRun(dc, { id, ...identity, expectedUsageRevision: "1", atMs });
  await sdk.startBillingExecution(dc, {
    admissionId: id,
    ...identity,
    expectedUsageRevision: "2",
    atMs,
  });
  const observed = String(BigInt(atMs) + 1000n);
  await sdk.heartbeatBillingExecution(dc, {
    ...identity,
    expectedUsageRevision: "3",
    atMs: observed,
  });
  const measured = (await sdk.getBillingExecution(dc, { teamId: f.teamId, runId })).data
    .billingExecution;
  assert.equal(measured.startedAtMs, atMs);
  assert.equal(measured.observedAtMs, observed);
  await sdk.finishBillingExecution(dc, {
    ...identity,
    expectedUsageRevision: "4",
    atMs: observed,
    outcome: "success",
  });
  assert.equal(
    (await sdk.getBillingExecution(dc, { teamId: f.teamId, runId })).data.billingExecution.outcome,
    "success",
  );
  assert.equal(
    (await sdk.getBillingAdmission(dc, { teamId: f.teamId, id })).data.billingAdmission.openJobId,
    null,
  );
  await assert.rejects(
    sdk.heartbeatBillingExecution(dc, { ...identity, expectedUsageRevision: "5", atMs: observed }),
  );
});

test("CommonJS default SDK and admission expiry preserve queued jobs", async (t) => {
  const f = await fixture(t);
  const cjs = createRequire(import.meta.url)("@openci/billing-admin");
  assert.equal(
    (await cjs.getBillingContext({ teamId: f.teamId, userId: f.userId })).data.customer,
    null,
  );
  const cardSessionId = await cardFixture(dc, f).register();
  const p = await period(f, {
    id: `postpaid:${f.teamId}:1970-01`,
    startsAt: "1",
    endsAt: "3600",
  });
  const job = await seedJob(f);
  const id = randomUUID();
  // Older executors still send the optional VM name on the wire.
  await dc.executeMutation("CreateBillingAdmission", {
    id,
    teamId: f.teamId,
    jobId: job.id,
    workerHost: "test-worker",
    vmName: "legacy-vm",
    cardSessionId,
    livemode: false,
    periodId: p.id,
    atMs: "1000",
  });
  const admission = (await sdk.getBillingAdmission(dc, { teamId: f.teamId, id })).data
    .billingAdmission;
  assert.equal(admission.openJobId, job.id);
  assert.equal(admission.runId, null);
  await sdk.expireBillingAdmission(dc, {
    id,
    teamId: f.teamId,
    expectedUsageRevision: "1",
    atMs: "121000",
  });
  assert.equal((await sdk.getBillingJob(dc, { id: job.id })).data.job.status, "QUEUED");
});

test("all billing SDK operations reject Firebase clients, including team members", async (t) => {
  const f = await fixture(t);
  const team = { teamId: f.teamId };
  const member = { ...team, userId: f.userId };
  const identity = { ...team, jobId: "job", workerHost: "worker", runId: "run" };
  const execution = { ...identity, expectedUsageRevision: "0", atMs: "1000" };
  const c = { ...team, livemode: false, idempotencyKey: "key", stripeCustomerId: "customer" };
  const cases = [
    [sdk.getBillingContext, member],
    [sdk.getBillingMembership, member],
    [sdk.getBillingTeamDeletion, member],
    [sdk.getDueBillingTeamDeletions, undefined],
    [sdk.completeBillingTeamCleanup, team],
    [sdk.deferBillingTeamCleanup, team],
    [sdk.acknowledgeBillingCredentialCleanup, { ...team, path: "path", kind: "secret" }],
    [sdk.getBillingCustomerByStripeId, { stripeCustomerId: "customer", livemode: false }],
    [sdk.getBillingPeriod, { ...team, id: "period" }],
    [sdk.getBillingJob, { id: "job" }],
    [sdk.deleteBillingTeam, deletion(f)],
    [
      sdk.createBillingPeriod,
      {
        ...team,
        id: "period",
        planId: "pro",
        periodType: "paid",
        startsAt: "1",
        endsAt: "2",
        allowanceSeconds: "1",
      },
    ],
    [
      sdk.createBillingCustomerCreation,
      { ...member, idempotencyKey: "key", livemode: false, createdAt: "1" },
    ],
    [sdk.recordBillingCustomer, c],
    [sdk.closeBillingCheckoutCreation, { ...c, stripeCheckoutSessionId: "session", closedAt: "2" }],
    [sdk.getTeamMonthlyUsage, { ...team, month: "2026-11-01" }],
    [
      sdk.recordMonthlyUsageCredit,
      { ...team, month: "2026-11-01", reference: "test", amountJpy: "1" },
    ],
    [sdk.getClosedMonthlyStatement, { ...team, month: "2020-04-01" }],
    [sdk.closeTeamMonthlyStatement, { ...team, month: "2020-04-01", currency: "JPY" }],
    [sdk.linkMonthlyStatementInvoice, { ...team, month: "2020-04-01", invoiceId: "in_test" }],
    [sdk.getBillingAdmission, { ...team, id: "admission" }],
    [
      sdk.createBillingAdmission,
      {
        ...team,
        id: "admission",
        jobId: "job",
        workerHost: "worker",
        periodId: "period",
        cardSessionId: "session",
        livemode: false,
        atMs: "1000",
      },
    ],
    [sdk.bindBillingAdmissionRun, { ...execution, id: "admission" }],
    [
      sdk.expireBillingAdmission,
      { ...team, id: "admission", expectedUsageRevision: "0", atMs: "1000" },
    ],
    [sdk.getBillingExecution, { ...team, runId: "run" }],
    [sdk.startBillingExecution, { ...execution, admissionId: "admission" }],
    [sdk.heartbeatBillingExecution, execution],
    [sdk.finishBillingExecution, { ...execution, outcome: "success" }],
    [
      sdk.expireBillingExecution,
      { ...team, runId: "run", expectedUsageRevision: "0", atMs: "1000" },
    ],
  ];
  for (const actor of [
    { impersonate: { authClaims: { sub: f.userId, firebase: { sign_in_provider: "password" } } } },
    { impersonate: { authClaims: { sub: f.userId, firebase: { sign_in_provider: "anonymous" } } } },
    { impersonate: { unauthenticated: true } },
  ]) {
    for (const [operation, variables] of cases) {
      await assert.rejects(
        variables === undefined ? operation(dc, actor) : operation(dc, variables, actor),
        /permission|auth|access denied/i,
      );
    }
  }
  assert.equal(cases.length, 29);
  assert.equal((await context(f)).account, null);
});

test("Customer creation rejects outsiders and members whose access was revoked", async (t) => {
  const f = await fixture(t);
  const input = {
    teamId: f.teamId,
    userId: "outsider",
    livemode: false,
    idempotencyKey: randomUUID(),
    createdAt: "1",
  };
  await assert.rejects(sdk.createBillingCustomerCreation(dc, input), /Team access denied/);
  await graphql(
    `
      mutation Revoke($teamId: String!) {
        teamMember_deleteMany(where: { teamId: { eq: $teamId } })
      }
    `,
    { teamId: f.teamId },
  );
  await assert.rejects(
    sdk.createBillingCustomerCreation(dc, { ...input, userId: f.userId }),
    /Team access denied/,
  );
});

test("deletion durably captures cleanup and a private receipt before cascading credentials", async (t) => {
  const f = await fixture(t);
  const path = `projects/demo-openci/secrets/team-${randomUUID()}/versions/1`;
  const oauth = `projects/demo-openci/secrets/openci-github-${randomUUID()}/versions/1`;
  await graphql(
    `
      mutation Seed($teamId: String!, $path: String!, $oauth: String!) @transaction {
        secretReference_insert(
          data: {
            teamId: $teamId
            name: "TOKEN"
            secretVersionPath: $path
            createdAt: 1
            updatedAt: 1
          }
        )
        gitHubConnectionRequest_insert(
          data: {
            id: $teamId
            teamId: $teamId
            userId: "actor"
            stateHash: $teamId
            codeVerifierSecretVersionPath: $oauth
            createdAt: 1
            expiresAt: 2
          }
        )
      }
    `,
    { teamId: f.teamId, path, oauth },
  );
  await sdk.deleteBillingTeam(dc, deletion(f));
  assert.ok(
    (await sdk.getBillingTeamDeletion(dc, { teamId: f.teamId, userId: f.userId })).data.receipt,
  );
  assert.equal(
    (await sdk.getBillingTeamDeletion(dc, { teamId: f.teamId, userId: "other" })).data.receipt,
    null,
  );
  assert.ok(
    !(await sdk.getDueBillingTeamDeletions(dc)).data.deletions.some((d) => d.teamId === f.teamId),
  );
  await graphql(
    `
      mutation Due($teamId: String!) {
        billingTeamDeletion_update(
          key: { teamId: $teamId }
          data: { cleanupAfter: "2000-01-01T00:00:00Z" }
        )
      }
    `,
    { teamId: f.teamId },
  );
  const cleanup = (await sdk.getDueBillingTeamDeletions(dc)).data.deletions.find(
    (d) => d.teamId === f.teamId,
  );
  assert.deepEqual(cleanup.secretPaths, [path]);
  assert.deepEqual(cleanup.githubPaths, [oauth]);
  await sdk.acknowledgeBillingCredentialCleanup(dc, { teamId: f.teamId, path, kind: "secret" });
  const partial = (await sdk.getDueBillingTeamDeletions(dc)).data.deletions.find(
    (d) => d.teamId === f.teamId,
  );
  assert.deepEqual(partial.secretPaths, []);
  assert.deepEqual(partial.githubPaths, [oauth]);
  await assert.rejects(sdk.completeBillingTeamCleanup(dc, { teamId: f.teamId }));
  await sdk.acknowledgeBillingCredentialCleanup(dc, {
    teamId: f.teamId,
    path: oauth,
    kind: "github",
  });
  await sdk.deferBillingTeamCleanup(dc, { teamId: f.teamId });
  assert.ok(
    !(await sdk.getDueBillingTeamDeletions(dc)).data.deletions.some((d) => d.teamId === f.teamId),
  );
  await sdk.completeBillingTeamCleanup(dc, { teamId: f.teamId });
  assert.ok(
    (await sdk.getBillingTeamDeletion(dc, { teamId: f.teamId, userId: f.userId })).data.receipt,
  );
});

test("old clients cannot purchase monthly plans for any team or create Stripe resources", async (t) => {
  const f = await fixture(t);
  const service = new Billing(new BillingStore(dc), null, config);
  for (const planId of ["light", "pro"]) {
    await assert.rejects(
      service.execute(f.userId, { action: "checkout", teamId: f.teamId, planId }),
      /invalid_request/,
    );
    await assert.rejects(
      service.execute("outsider", { action: "checkout", teamId: f.teamId, planId }),
      /invalid_request/,
    );
  }
  const stored = await context(f);
  assert.equal(stored.customer, null);
  assert.equal(stored.checkout, null);
});

test("a team in the former complimentary list uses its current card for status and CI", async (t) => {
  const f = await fixture(t);
  const card = cardFixture(dc, f);
  const settings = billingConfig({
    BILLING_ENABLED: "true",
    STRIPE_LIVEMODE: "false",
    STRIPE_SECRET_KEY: "sk_test_fake",
    BILLING_DASHBOARD_ORIGIN: config.origin,
    STRIPE_PORTAL_CONFIGURATION_ID: config.portalId,
    BILLING_COMPLIMENTARY_PRO_TEAM_IDS: f.teamId,
  });
  const billing = new Billing(new BillingStore(dc), card.api.stripe, settings);
  const status = () => billing.execute(f.userId, { action: "status", teamId: f.teamId });
  assert.equal((await status()).canStartCi, false);
  const sessionId = await card.register();
  const registered = await status();
  assert.equal(registered.cardSetupStatus, "registered");
  assert.equal(registered.canStartCi, true);
  assert.ok(registered.monthlyUsage);
  assert.equal(await billing.cardSessionForCi(f.teamId, false), sessionId);
  card.state.defaultMethod = null;
  const removed = await status();
  assert.equal(removed.cardSetupStatus, "needs_card");
  assert.equal(removed.canStartCi, false);
  assert.equal(await billing.cardSessionForCi(f.teamId, false), null);
});

test("card setup records explicit team consent once and verifies the card on signed completion", async (t) => {
  const f = await fixture(t);
  const c = cardFixture(dc, f);
  await assert.rejects(c.service.execute("outsider", c.input));
  await assert.rejects(
    c.service.execute(f.userId, { ...c.input, termsVersion: "old" }),
    /card_consent_required/,
  );
  assert.equal(c.api.requests.length, 0);
  const [a, b] = await Promise.all([c.start(), c.start()]);
  assert.deepEqual(a, b);
  assert.equal(c.sessions.size, 1);
  const s = [...c.sessions.values()][0];
  const before = (await context(f)).cardSetup;
  assert.equal(before.sessionId, s.id);
  assert.equal(before.consentedBy, f.userId);
  assert.equal(before.termsVersion, cardTermsVersion);
  assert.ok(Date.parse(before.consentedAt));
  assert.equal((await c.status()).cardSetupStatus, "pending");
  assert.equal(c.state.writes, 0);
  c.complete(s);
  s.setup_intent.payment_method.customer = "cus_other";
  await assert.rejects(c.webhook(s));
  assert.equal(c.state.writes, 0);
  assert.equal((await context(f)).cardSetup.status, "pending");
  c.complete(s);
  const resolve = c.service.store.resolveCardSetup.bind(c.service.store);
  c.service.store.resolveCardSetup = async () => {
    throw new Error("ledger offline");
  };
  await assert.rejects(c.webhook(s), /ledger offline/);
  assert.equal(c.state.defaultMethod, "pm_card_visa");
  c.service.store.resolveCardSetup = resolve;
  c.state.defaultMethod = "pm_portal_replacement";
  s.setup_intent.payment_method.customer = null;
  assert.equal(await c.webhook(s), 204);
  const registered = (await context(f)).cardSetup;
  assert.equal(registered.status, "registered");
  assert.equal(registered.paymentMethodId, "pm_card_visa");
  assert.equal(registered.consentedAt, before.consentedAt);
  assert.ok(Date.parse(registered.resolvedAt));
  assert.equal(c.state.defaultMethod, "pm_portal_replacement");
  assert.equal(await c.webhook(s), 204);
  assert.equal(c.state.writes, 1);
  assert.deepEqual((await context(f)).cardSetup, registered);
  assert.deepEqual(await c.start(), { registered: true });
  const status = await c.status();
  assert.equal(status.cardSetupStatus, "registered");
  assert.equal(status.canStartCi, true);
  assert.equal(await c.service.cardSessionForCi(f.teamId, false), s.id);
  assert.equal((await context({ teamId: f.otherTeamId, userId: f.userId })).cardSetup, null);
  c.state.defaultMethod = null;
  assert.equal((await c.status()).cardSetupStatus, "needs_card");
  assert.equal((await c.status()).canStartCi, false);
  assert.equal(await c.service.cardSessionForCi(f.teamId, false), null);
  await assert.rejects(c.service.cardSessionForCi(f.teamId, true));
});

test("expired card setup can be retried and refresh recovers a missed completion", async (t) => {
  const f = await fixture(t);
  const c = cardFixture(dc, f);
  await c.start();
  const first = [...c.sessions.values()][0];
  first.status = "expired";
  assert.equal(await c.webhook(first, "checkout.session.expired"), 204);
  assert.equal((await c.status()).cardSetupStatus, "unregistered");
  await c.start();
  const second = [...c.sessions.values()][1];
  assert.notEqual(first.id, second.id);
  assert.equal(await c.webhook(first), 204);
  c.complete(second);
  second.setup_intent.status = "requires_action";
  await assert.rejects(c.webhook(second));
  assert.equal(c.state.writes, 0);
  c.complete(second);
  assert.equal((await c.status()).cardSetupStatus, "registered");
  assert.equal((await context(f)).cardSetup.sessionId, second.id);
  assert.equal(c.state.writes, 1);
});

test("team deletion closes an unfinished setup before a late webhook can register a card", async (t) => {
  const f = await fixture(t);
  const c = cardFixture(dc, f);
  await c.start();
  const open = [...c.sessions.values()][0];
  assert.deepEqual(await c.service.execute(f.userId, { action: "deleteTeam", teamId: f.teamId }), {
    success: true,
  });
  assert.equal(open.status, "expired");
  assert.equal((await c.service.store.cardSetup(f.teamId)).status, "expired");
  assert.equal(await c.webhook(open), 204);
  assert.equal(c.state.writes, 0);
});

test("card setup operations reject direct clients and consent checks durable team membership", async (t) => {
  const f = await fixture(t);
  const c = await customer(f);
  const vars = {
    teamId: f.teamId,
    stripeCustomerId: c.stripeCustomerId,
    livemode: false,
    sessionId: "cs_setup",
  };
  for (const [operation, input] of [
    [sdk.getBillingCardSetup, { teamId: f.teamId }],
    [sdk.recordBillingCardConsent, { ...vars, userId: f.userId, termsVersion: cardTermsVersion }],
    [sdk.resolveBillingCardSetup, { ...vars, paymentMethodId: "pm_test" }],
    [
      sdk.confirmBillingCardReady,
      { teamId: f.teamId, sessionId: vars.sessionId, livemode: vars.livemode },
    ],
  ]) {
    await assert.rejects(
      operation(dc, input, {
        impersonate: { authClaims: { sub: f.userId, firebase: { sign_in_provider: "password" } } },
      }),
      /permission|auth|access denied/i,
    );
  }
  await assert.rejects(
    sdk.recordBillingCardConsent(dc, {
      ...vars,
      userId: "outsider",
      termsVersion: cardTermsVersion,
    }),
  );
  assert.equal((await context(f)).cardSetup, null);
});
