import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { after, test } from "node:test";
import { initializeApp, deleteApp, getApps } from "firebase-admin/app";
import { getDataConnect } from "firebase-admin/data-connect";
import { getFunctions } from "firebase-admin/functions";
import { getStorage } from "firebase-admin/storage";
import * as sdk from "@openci/dispatch-admin";
import { goldenConnection, goldenUpdates } from "../../lib/functions/golden_updates.js";

const host = process.env.DATA_CONNECT_EMULATOR_HOST;
assert.match(host ?? "", /^(127\.0\.0\.1|localhost):\d+$/);
const app = initializeApp({ projectId: "demo-openci" });
const dc = getDataConnect(sdk.connectorConfig, app);
after(() => Promise.all(getApps().map(deleteApp)));
async function graphql(query, variables) {
  const response = await fetch(
    "http://" +
      host +
      "/v1/projects/demo-openci/locations/asia-northeast1/services/openci-b1b91-service:executeGraphql",
    {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ query, variables }),
    },
  );
  const result = await response.json();
  assert.ok(response.ok && !result.errors?.length, JSON.stringify(result));
  return result.data;
}
test("golden submission binds the member and active repository and reuses ordinary Linux dispatch state", async (t) => {
  const id = randomUUID();
  const repoId = String(Math.floor(Math.random() * 1000000000) + 100);
  await graphql(
    'mutation Seed($id:String!,$repo:Int64!){ team_insert(data:{id:$id,name:"Golden test",createdAt:1,updatedAt:1}) teamMember_insert(data:{teamId:$id,userId:"user"}) gitHubConnection_insert(data:{id:$id,teamId:$id,githubApiBaseUrl:"https://api.github.com",githubAppId:1,installationId:2,repositoryId:$repo,repositoryName:"app",accountId:10,accountType:"Organization",accountLogin:"org",verifiedByUserId:"user",verifiedByGitHubUserId:11,verifiedAt:1,status:"active"}) }',
    { id, repo: repoId },
  );
  t.after(() =>
    graphql(
      "mutation Cleanup($id:String!){buildJob_deleteMany(where:{teamId:{eq:$id}}) gitHubConnection_deleteMany(where:{teamId:{eq:$id}}) teamMember_deleteMany(where:{teamId:{eq:$id}}) team_delete(id:$id)}",
      { id },
    ),
  );
  const access = { teamId: id, uid: "user", repositoryId: repoId, appId: "1" };
  const { data } = await sdk.getGoldenAccess(dc, access);
  assert.deepEqual(goldenConnection(data, id, "org/app"), { id, owner: "org", repo: "app" });
  assert.equal(goldenConnection(data, id, "another/app"), null);
  assert.equal(
    goldenConnection(
      (await sdk.getGoldenAccess(dc, { ...access, uid: "outsider" })).data,
      id,
      "org/app",
    ),
    null,
  );
  const vars = {
    id,
    teamId: id,
    uid: "user",
    connectionId: id,
    owner: "org",
    repo: "app",
    repositoryId: repoId,
    sha: "a".repeat(64),
    package: "apps/ui",
    base: null,
    flutter: "3.47.8",
  };
  await assert.rejects(sdk.createGoldenJob(dc, { ...vars, uid: "outsider" }));
  await sdk.createGoldenJob(dc, vars);
  await assert.rejects(sdk.createGoldenJob(dc, vars));
  const stored = (await sdk.getGoldenJob(dc, { id })).data;
  assert.equal(stored.job.status, "QUEUED");
  assert.equal(stored.job.goldenSourceHash, vars.sha);
  assert.deepEqual(stored.cardWait, []);

  // Real callable, auth checks and database. Only object storage and the task
  // queue are substituted at the network boundary.
  process.env.OPENCI_LINUX_PILOT_REPOSITORY_ID = repoId;
  process.env.GITHUB_APP_ID = "1";
  process.env.GCLOUD_PROJECT = "demo-openci";
  const request = { teamId: id, repository: "org/app", requestId: "1".repeat(32) };
  const call = (data, uid = "user") =>
    goldenUpdates.run({
      data: { ...request, ...data },
      auth: { uid, token: {} },
      rawRequest: { headers: { authorization: "Bearer test-user" } },
    });
  assert.deepEqual(await call({ action: "prepare" }), { uid: "user", base: null });
  await assert.rejects(call({ action: "prepare" }, "outsider"), { code: "permission-denied" });
  await assert.rejects(call({ action: "prepare", repository: "another/app" }), {
    code: "permission-denied",
  });
  const signed = [];
  t.mock.method(getStorage(app), "bucket", (name) => {
    assert.equal(name, "demo-openci-openci-goldens");
    return {
      file(path) {
        return {
          getMetadata: async () => [{ size: "9" }],
          exists: async () => [true],
          getSignedUrl: async (options) => {
            signed.push({ path, ...options });
            return ["https://storage.googleapis.com/test/" + path];
          },
        };
      },
    };
  });
  const tasks = new Map();
  t.mock.method(getFunctions(app), "taskQueue", () => ({
    enqueue: async (payload, options) => {
      if (tasks.has(options.id)) throw { code: "functions/task-already-exists" };
      tasks.set(options.id, payload);
    },
  }));
  const source = { sha: vars.sha, size: 9, package: "apps/ui", base: null, flutter: "3.47.8" };
  // New repositories use the same authenticated billing check as the dashboard.
  process.env.OPENCI_LINUX_PILOT_REPOSITORY_ID = "";
  const fetchBefore = globalThis.fetch;
  let billingStatus = { canStartCi: true, cardSetupStatus: null };
  let billingCalls = 0;
  t.mock.method(globalThis, "fetch", (url, init) => {
    if (String(url) !== "https://asia-northeast1-demo-openci.cloudfunctions.net/teamBilling")
      return fetchBefore(url, init);
    billingCalls++;
    assert.equal(init.headers.authorization, "Bearer test-user");
    assert.equal(init.redirect, "error");
    assert.deepEqual(JSON.parse(init.body), { data: { action: "status", teamId: id } });
    return Response.json({ result: billingStatus });
  });
  await assert.rejects(call({ action: "upload", ...source }, "outsider"), {
    code: "permission-denied",
  });
  assert.equal(billingCalls, 0);
  for (const action of ["prepare", "upload", "start"]) {
    await assert.rejects(call({ action, ...source }), { code: "failed-precondition" });
  }
  assert.equal(signed.length, 0);
  assert.equal(tasks.size, 0);
  billingStatus = { canStartCi: true, cardSetupStatus: "registered" };
  assert.deepEqual(await call({ action: "prepare", repository: "OrG/App" }), {
    uid: "user",
    base: null,
  });
  const upload = await call({ action: "upload", ...source });
  billingStatus = { canStartCi: false, cardSetupStatus: "needs_card" };
  await assert.rejects(call({ action: "start", ...source }), { code: "failed-precondition" });
  billingStatus = null;
  await assert.rejects(call({ action: "start", ...source }), { code: "unavailable" });
  assert.equal(tasks.size, 0);
  billingStatus = { canStartCi: true, cardSetupStatus: "registered" };
  const job = await call({ action: "start", ...source });
  assert.equal(job.id, upload.id);
  assert.deepEqual(await call({ action: "start", ...source }), job);
  assert.equal(tasks.size, 1);
  const callsBeforePoll = billingCalls;
  assert.deepEqual(await call({ action: "status" }), { id: job.id, status: "QUEUED" });
  assert.equal(billingCalls, callsBeforePoll);
  await assert.rejects(call({ action: "start", ...source, package: "other" }), {
    code: "already-exists",
  });
  assert.equal(signed[0].path, "sources/" + job.id + "/" + vars.sha);
  assert.deepEqual(signed[0].extensionHeaders, {
    "content-length": "9",
    "x-goog-if-generation-match": "0",
  });
  await graphql(
    'mutation Finish($id:String!){buildJob_update(id:$id,data:{status:"SUCCESS",latestRunId:"run-1"})}',
    { id: job.id },
  );
  assert.equal((await call({ action: "status" })).status, "SUCCESS");
  assert.equal(signed[1].path, "results/" + job.id + "/run-1");
  assert.equal(signed[1].action, "read");
});

test("an installation-wide connection uses its team's planned repository until an explicit connection takes precedence", async () => {
  const team = randomUUID();
  const other = randomUUID();
  const repoId = String(Math.floor(Math.random() * 1000000000) + 100);
  await graphql(
    `
      mutation Seed($team: String!, $other: String!, $repo: Int64!) {
        a: team_insert(data: { id: $team, name: "A", createdAt: 1, updatedAt: 1 })
        b: team_insert(data: { id: $other, name: "B", createdAt: 1, updatedAt: 1 })
        teamMember_insert(data: { teamId: $team, userId: "member" })
        gitHubConnection_insert(
          data: {
            id: $team
            teamId: $team
            githubApiBaseUrl: "https://api.github.com"
            githubAppId: 1
            installationId: 7
            accountId: 8
            accountType: "Organization"
            accountLogin: "Legacy"
            verifiedByUserId: "member"
            verifiedByGitHubUserId: 9
            verifiedAt: 1
            status: "active"
          }
        )
        buildJob_insert(
          data: {
            id: $team
            teamId: $team
            status: "SUCCESS"
            owner: "Legacy"
            repo: "Mobile"
            repositoryId: $repo
            installationId: "7"
            githubBaseUrl: "https://github.com"
            commitSha: "0123456789"
            workflowName: "test"
            workflowFileName: "test.dart"
            createdAt: 1
            updatedAt: 1
          }
        )
      }
    `,
    { team, other, repo: repoId },
  );
  try {
    const vars = { teamId: team, uid: "member", appId: "1" };
    const resolve = async (name, uid = vars.uid) =>
      (await sdk.resolveGoldenRepository(dc, { ...vars, uid, owner: "legacy", repo: name })).data
        .candidate;
    assert.deepEqual(await resolve("mOBIle"), { repositoryId: repoId });
    assert.equal((await resolve("unconnected"))?.repositoryId ?? null, null);
    assert.equal(await resolve("Mobile", "outsider"), null);
    const authorize = async () =>
      goldenConnection(
        (await sdk.getGoldenAccess(dc, { ...vars, repositoryId: repoId })).data,
        team,
        "legacy/mobile",
      );
    assert.deepEqual(await authorize(), { id: team, owner: "Legacy", repo: "Mobile" });
    await graphql(
      `
        mutation Claim($other: String!, $repo: Int64!) {
          gitHubConnection_insert(
            data: {
              id: $other
              teamId: $other
              githubApiBaseUrl: "https://api.github.com"
              githubAppId: 1
              installationId: 7
              repositoryId: $repo
              repositoryName: "Mobile"
              accountId: 8
              accountType: "Organization"
              accountLogin: "Legacy"
              verifiedByUserId: "owner"
              verifiedByGitHubUserId: 9
              verifiedAt: 2
              status: "active"
            }
          )
        }
      `,
      { other, repo: repoId },
    );
    assert.equal(await authorize(), null);
    await assert.rejects(
      sdk.createGoldenJob(dc, {
        id: randomUUID(),
        teamId: team,
        uid: vars.uid,
        connectionId: team,
        owner: "Legacy",
        repo: "Mobile",
        repositoryId: repoId,
        sha: "b".repeat(64),
        package: ".",
      }),
      /Repository connection changed/,
    );
  } finally {
    await graphql(
      `
        mutation Cleanup($team: String!, $other: String!) {
          buildJob_delete(id: $team)
          gitHubConnection_deleteMany(where: { teamId: { in: [$team, $other] } })
          teamMember_deleteMany(where: { teamId: { eq: $team } })
          team_deleteMany(where: { id: { in: [$team, $other] } })
        }
      `,
      { team, other },
    );
  }
});
