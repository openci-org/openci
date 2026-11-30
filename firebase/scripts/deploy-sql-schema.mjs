import { glob, readFile } from "node:fs/promises";
import path from "node:path";
import { AuthTypes, Connector } from "@google-cloud/cloud-sql-connector";
import { Client } from "pg";
import { parse as parseYaml } from "yaml";

const project = "openci-b1b91";
const location = "asia-northeast1";
const service = `${project}-service`;
const instance = `${project}-instance`;
const database = `${project}-database`;
const sqlOwner = `firebaseowner_${database}_public`;
const region = `projects/${project}/locations/${location}`;
const schemaName = `${region}/services/${service}/schemas/main`;
const api = "https://firebasedataconnect.googleapis.com/v1/";

export async function loadSqlRelease(root, entry) {
  if (entry?.source !== "dataconnect") throw new Error("Unexpected SQL Connect source");
  const dir = path.join(root, "firebase", entry.source);
  const spec = parseYaml(await readFile(path.join(dir, "dataconnect.yaml"), "utf8"));
  const pg = spec?.schema?.datasource?.postgresql;
  if (
    spec?.serviceId !== service ||
    spec.location !== location ||
    pg?.cloudSql?.instanceId !== instance ||
    pg.database !== database ||
    (pg.schema ?? "public") !== "public" ||
    pg.schemaValidation !== "COMPATIBLE"
  ) {
    throw new Error("SQL Connect CD requires the production database and COMPATIBLE validation");
  }
  const schemaDir = path.join(dir, spec.schema.source);
  const files = [];
  for await (const file of glob("**/*.{gql,graphql}", { cwd: schemaDir })) {
    files.push({ path: file, content: await readFile(path.join(schemaDir, file), "utf8") });
  }
  if (!files.length || !spec.connectorDirs?.length) throw new Error("Empty schema or connectors");
  const targets = [];
  for (const connectorDir of spec.connectorDirs) {
    const yaml = await readFile(path.join(dir, connectorDir, "connector.yaml"), "utf8");
    const { connectorId } = parseYaml(yaml);
    if (
      typeof connectorId !== "string" ||
      !/^[a-z][a-z0-9-]*$/.test(connectorId) ||
      connectorId === "schema"
    ) {
      throw new Error("Invalid SQL Connect deployment selector");
    }
    const target = `dataconnect:${service}:${connectorId}`;
    if (targets.includes(target)) throw new Error("Duplicate SQL Connect deployment selector");
    targets.push(target);
  }
  return { files, targets: targets.join(",") };
}

// Accept only Firebase's compatible SQL plan. Auth, GraphQL, connector and
// unrecognized precondition errors require a separate rollout.
function compatibleStatements(error) {
  const details = error?.details ?? [];
  const plans = details.filter((d) => d["@type"]?.endsWith(".IncompatibleSqlSchemaError"));
  const violations = details
    .filter((d) => d["@type"] === "type.googleapis.com/google.rpc.PreconditionFailure")
    .flatMap((d) => d.violations ?? []);
  const [plan] = plans;
  const known = details.every(
    (d) =>
      d === plan ||
      d["@type"] === "type.googleapis.com/google.rpc.PreconditionFailure" ||
      d["@type"] === "type.googleapis.com/google.rpc.RequestInfo",
  );
  if (
    plans.length !== 1 ||
    !known ||
    !violations.length ||
    violations.some((v) => v.type !== "INCOMPATIBLE_SCHEMA") ||
    plan.destructive ||
    !Array.isArray(plan.diffs) ||
    !plan.diffs.length ||
    plan.diffs.some((d) => d.destructive || typeof d.sql !== "string" || !d.sql.trim())
  ) {
    throw new Error("SQL Connect did not return a compatible, non-destructive migration");
  }
  return plan.diffs.map((d) => d.sql);
}

export async function migrateDatabase(statements, authClient) {
  const connector = new Connector({ auth: authClient });
  let client;
  try {
    const options = await connector.getOptions({
      instanceConnectionName: `${project}:${location}:${instance}`,
      authType: AuthTypes.IAM,
    });
    client = new Client({
      ...options,
      database,
      user: `openci-functions-cd@${project}.iam`,
      connectionTimeoutMillis: 30000,
    });
    await client.connect();
    await client.query("BEGIN");
    await client.query(`SET LOCAL ROLE "${sqlOwner}"`);
    await client.query("SET LOCAL lock_timeout = '5s'");
    await client.query("SET LOCAL statement_timeout = '5min'");
    for (const statement of statements) await client.query(statement);
    await client.query("COMMIT");
  } finally {
    // Closing the session rolls back the entire open transaction on any error.
    try {
      await client?.end();
    } finally {
      connector.close();
    }
  }
}

export async function deploySqlSchema({
  release,
  send,
  wait,
  migrate,
  checkConnectors,
  beginUpdate,
  log,
}) {
  const { data: live } = await send({
    method: "GET",
    url: `${api}${schemaName}?fields=etag,reconciling,datasources`,
  });
  const pg = live.datasources?.[0]?.postgresql;
  if (
    !live.etag ||
    live.reconciling ||
    live.datasources?.length !== 1 ||
    pg?.cloudSql?.instance !== `${region}/instances/${instance}` ||
    pg.database !== database ||
    (pg.schema ?? "public") !== "public" ||
    pg.schemaValidation !== "COMPATIBLE"
  ) {
    throw new Error("Unexpected live SQL Connect datasource or schema revision");
  }
  await checkConnectors();

  const patch = async (validateOnly) => {
    const url = `${api}${schemaName}?updateMask=source&validateOnly=${validateOnly}`;
    let operation;
    try {
      ({ data: operation } = await send({
        method: "PATCH",
        url,
        data: { name: schemaName, etag: live.etag, source: { files: release.files } },
      }));
    } catch (error) {
      if (!validateOnly || error.response?.status !== 400) throw error;
      if (!error.response.data?.error) throw error;
      return { error: error.response.data.error };
    }
    for (let i = 0; !operation.done; i++) {
      if (i >= 150 || !operation.name?.startsWith(`${region}/operations/`)) {
        throw new Error("SQL Connect schema operation did not complete");
      }
      await wait(2000);
      ({ data: operation } = await send({ method: "GET", url: api + operation.name }));
    }
    return operation;
  };
  log("Validating the tagged SQL Connect schema against the live database.");
  const validation = await patch(true);
  if (validation.error) {
    const statements = compatibleStatements(validation.error);
    log(`Applying ${statements.length} compatible PostgreSQL changes in one transaction.`);
    beginUpdate();
    await migrate(statements);
    if ((await patch(true)).error)
      throw new Error("Migration did not satisfy the SQL Connect schema");
  }
  log("Publishing the validated SQL Connect schema.");
  beginUpdate();
  if ((await patch(false)).error) throw new Error("SQL Connect schema publication failed");
}
