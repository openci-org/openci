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
    goldenUpdates.run({ data: { ...request, ...data }, auth: { uid, token: {} } });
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
  const upload = await call({ action: "upload", ...source });
  const job = await call({ action: "start", ...source });
  assert.equal(job.id, upload.id);
  assert.deepEqual(await call({ action: "start", ...source }), job);
  assert.equal(tasks.size, 1);
  assert.deepEqual(await call({ action: "status" }), { id: job.id, status: "QUEUED" });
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
