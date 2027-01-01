import { spawn } from "node:child_process";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath, pathToFileURL } from "node:url";
import { parse as parseEnv } from "dotenv";
import { declaredParams, Expression } from "firebase-functions/params";
import { GoogleAuth } from "google-auth-library";
import { deploySqlSchema, loadSqlRelease, migrateDatabase } from "./deploy-sql-schema.mjs";

export const projectId = "openci-b1b91";
export const serviceAccount = `openci-functions-cd@${projectId}.iam.gserviceaccount.com`;
export const lockBucket = `${projectId}-functions-cd`;
export const lockObject = "production/openci/lock.json";
export const successObject = "production/openci/last-success.json";
export const credentialVariable = "FIREBASE_FUNCTIONS_CD_SERVICE_ACCOUNT_JSON_BASE64";
export const environmentVariable = "FIREBASE_FUNCTIONS_CD_ENV_BASE64";
export const firebaseToolsVersion = "15.37.0";
const repositoryUrl = "https://github.com/openci-org/openci.git";
const latestReleaseUrl = "https://api.github.com/repos/openci-org/openci/releases/latest";
const tagPrefix = "refs/tags/";

function decoded(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) {
    throw new Error("Functions CD credentials and runtime configuration are required");
  }
  const text = new TextDecoder("utf-8", { fatal: true }).decode(Buffer.from(value, "base64"));
  if (!text.trim() || text.includes("\0")) throw new Error("Invalid Functions CD configuration");
  return text;
}

export function deploymentContext(environment) {
  const context = JSON.parse(environment.OPENCI_CONTEXT ?? "null");
  if (
    context?.schemaVersion !== 1 ||
    context.event !== "push" ||
    typeof context.branch !== "string" ||
    !context.branch.startsWith(tagPrefix) ||
    context.branch.length === tagPrefix.length ||
    context.repository?.owner !== "openci-org" ||
    context.repository?.name !== "openci" ||
    context.repository?.githubBaseUrl !== "https://github.com" ||
    !/^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(context.commitSha ?? "") ||
    context.commitSha !== context.checkoutSha ||
    typeof context.runId !== "string" ||
    !context.runId ||
    context.runId !== environment.OPENCI_RUN_ID ||
    typeof context.jobId !== "string" ||
    !context.jobId ||
    context.jobId !== environment.OPENCI_BUILD_JOB_ID
  ) {
    throw new Error("Functions CD requires an OpenCI release tag");
  }
  return context;
}

async function latestReleaseRef(get) {
  const response = await get(latestReleaseUrl, {
    method: "GET",
    headers: { accept: "application/vnd.github+json" },
    cache: "no-store",
    redirect: "error",
    signal: AbortSignal.timeout(30000),
  });
  if (!response.ok) {
    await response.body?.cancel();
    if (response.status === 404) return null;
    throw new Error("Could not read the latest OpenCI release");
  }
  const release = await response.json();
  if (
    release?.draft !== false ||
    release.prerelease !== false ||
    typeof release.tag_name !== "string" ||
    !release.tag_name
  ) {
    throw new Error("Invalid latest OpenCI release");
  }
  return `${tagPrefix}${release.tag_name}`;
}

function uploadUrl(object, createOnly = false) {
  const url = new URL(`https://storage.googleapis.com/upload/storage/v1/b/${lockBucket}/o`);
  url.searchParams.set("uploadType", "media");
  url.searchParams.set("name", object);
  if (createOnly) url.searchParams.set("ifGenerationMatch", "0");
  return url.toString();
}

function command(executable, args, { cwd, env, capture = false }) {
  return new Promise((resolve, reject) => {
    const child = spawn(executable, args, {
      cwd,
      env,
      stdio: ["ignore", capture ? "pipe" : "inherit", "inherit"],
    });
    let output = "";
    child.stdout?.on("data", (data) => {
      output = (output + data.toString()).slice(-4096);
    });
    child.on("error", () => reject(new Error("CD command could not start")));
    child.on("close", (code) => {
      if (code === 0) resolve(output.trim());
      else reject(new Error("CD command failed"));
    });
  });
}

function deploymentCodebase(entries, codebase, source, runtime) {
  const matches = entries.filter((entry) => entry.codebase === codebase);
  if (matches.length !== 1 || matches[0].source !== source || matches[0].runtime !== runtime) {
    throw new Error(`Unexpected configuration for Functions codebase ${codebase}`);
  }
  const entry = matches[0];
  const ignore = new Set([
    ...(entry.ignore ?? []),
    ".env*",
    ".secret.local",
    ".deploy",
    "firebase.*.local.json",
  ]);
  if (source === ".") ignore.add("dart_functions");
  return { ...entry, ignore: [...ignore] };
}

async function nodeDotenv(dotenv, values, log) {
  // Loading the tested Functions entry point registers the tagged SDK parameters.
  await import("../lib/functions/index.js");
  const { retiredRepositories } = await import("../lib/functions/github_connection/config.js");
  retiredRepositories(values);
  const lines = [dotenv];
  const missing = [];
  for (const param of declaredParams) {
    // SecretParam and JsonSecretParam are resolved through Secret Manager.
    if (!(param instanceof Expression)) continue;
    const { name, options } = param;
    const fallback = options.default;
    if (Object.hasOwn(values, name) && (values[name].trim() || fallback !== undefined)) continue;
    if (fallback === undefined || fallback instanceof Expression) {
      missing.push(name);
      continue;
    }
    const value = Array.isArray(fallback) ? JSON.stringify(fallback) : String(fallback);
    lines.push(`${name}=${JSON.stringify(value)}`);
  }
  if (missing.length) {
    log(`Set these parameters in the Functions CD runtime configuration: ${missing.join(", ")}`);
    throw new Error("Functions CD runtime configuration is incomplete");
  }
  return lines.join("\n");
}

function plannerDotenv(values, invoker) {
  // The planner shares the GitHub App and Data Connect service with Node.
  const settings = {
    GITHUB_APP_ID: values.GITHUB_APP_ID,
    GITHUB_API_BASE_URL: values.GITHUB_API_BASE_URL,
    GITHUB_BASE_URL: values.GITHUB_BASE_URL,
    OPENCI_DATA_CONNECT_SERVICE_ID: values.OPENCI_DATA_CONNECT_SERVICE_ID,
    OPENCI_GENUINECI_CUTOVER: values.OPENCI_GENUINECI_CUTOVER ?? "all",
    OPENCI_GENUINECI_RETIRED_REPOSITORIES: values.OPENCI_GENUINECI_RETIRED_REPOSITORIES,
    OPENCI_PLANNER_SERVICE_ACCOUNT: values.OPENCI_PLANNER_SERVICE_ACCOUNT,
    OPENCI_PLANNER_INVOKER: invoker,
  };
  return (
    Object.entries(settings)
      .filter(([, value]) => value !== undefined)
      .map(([name, value]) => `${name}=${JSON.stringify(value)}`)
      .join("\n") + "\n"
  );
}

async function smokeCheck(plannerUrl, invoker, send, get) {
  // GET cannot create a webhook or start a planning task.
  const webhookUrl = `https://asia-northeast1-${projectId}.cloudfunctions.net/githubWebhookFsc`;
  for (const [url, expected] of [
    [webhookUrl, 405],
    [plannerUrl, 403],
  ]) {
    const response = await get(url, {
      method: "GET",
      redirect: "error",
      signal: AbortSignal.timeout(30000),
    });
    await response.body?.cancel();
    if (response.status !== expected) throw new Error("Functions smoke check failed");
  }
  const service = `projects/${projectId}/locations/asia-northeast1/services/process-webhook-task`;
  const { data } = await send({
    url: `https://run.googleapis.com/v2/${service}:getIamPolicy?options.requestedPolicyVersion=3`,
    method: "GET",
  });
  const bindings = data.bindings?.filter((binding) => binding.role === "roles/run.invoker") ?? [];
  const [binding] = bindings;
  if (
    bindings.length !== 1 ||
    binding.condition ||
    binding.members?.length !== 1 ||
    binding.members[0] !== `serviceAccount:${invoker}`
  ) {
    throw new Error("Planner is missing its private Node caller binding");
  }
}

/** An interrupted/failed deployment deliberately retains its lock for recovery. */
export async function deployFunctions({
  root,
  environment = process.env,
  run = command,
  request,
  migrate,
  get = fetch,
  wait = delay,
  lockAttempts = 120,
  log = console.log,
}) {
  const context = deploymentContext(environment);
  const gitOptions = { cwd: root, env: environment, capture: true };
  if ((await run("git", ["rev-parse", "HEAD"], gitOptions)) !== context.checkoutSha) {
    throw new Error("Checkout does not match the tested commit");
  }
  const credentialText = decoded(environment[credentialVariable]);
  const credentials = JSON.parse(credentialText);
  if (
    credentials.type !== "service_account" ||
    credentials.project_id !== projectId ||
    credentials.client_email !== serviceAccount ||
    typeof credentials.private_key !== "string" ||
    !credentials.private_key
  ) {
    throw new Error("Functions CD requires its dedicated production service account");
  }
  const runtimeEnvironment = decoded(environment[environmentVariable]);
  const values = parseEnv(runtimeEnvironment);
  const functionsEnvironment = await nodeDotenv(runtimeEnvironment, values, log);
  const invoker =
    values.OPENCI_API_SERVICE_ACCOUNT ?? `openci-functions@${projectId}.iam.gserviceaccount.com`;
  if (!/^[a-z][a-z0-9-]*@openci-b1b91\.iam\.gserviceaccount\.com$/.test(invoker)) {
    throw new Error("Functions CD requires a production API service account for the planner");
  }
  const base = JSON.parse(await readFile(path.join(root, "firebase/firebase.json"), "utf8"));
  const sql = await loadSqlRelease(root, base.dataconnect);
  const configuration = {
    dataconnect: { source: base.dataconnect.source },
    functions: [
      deploymentCodebase(base.functions, "openci", ".", "nodejs24"),
      deploymentCodebase(base.functions, "openci-planner", "dart_functions", "dart3"),
    ],
  };
  const auth = new GoogleAuth({
    credentials,
    scopes: [
      "https://www.googleapis.com/auth/cloud-platform",
      "https://www.googleapis.com/auth/sqlservice.login",
    ],
  });
  const send = (options) =>
    (request ?? ((options) => auth.request(options)))({
      ...options,
      timeout: 30000,
      retry: false,
      maxRedirects: 0,
    });
  const { branch: ref, checkoutSha: sha, runId, jobId } = context;
  const record = { tag: ref.slice(tagPrefix.length), sha, runId, jobId };
  let generation;
  log("Waiting for the production SQL Connect and Functions deployment lock.");
  for (let attempt = 0; attempt < lockAttempts; attempt++) {
    try {
      const { data } = await send({
        url: uploadUrl(lockObject, true),
        method: "POST",
        headers: { "content-type": "application/json" },
        data: JSON.stringify({ ...record, startedAt: new Date().toISOString() }),
      });
      if (!/^[1-9][0-9]*$/.test(data?.generation ?? "")) {
        throw new Error("Deployment lock ownership could not be confirmed");
      }
      generation = data.generation;
      break;
    } catch (error) {
      if (error?.response?.status !== 412) throw error;
      if (attempt + 1 < lockAttempts) await wait(10000);
    }
  }
  if (!generation) throw new Error("Production deployment is locked; inspect the current run");

  let startedDeployment = false;
  let finishedDeployment = false;
  let temporary;
  const createdFiles = [];
  try {
    if ((await latestReleaseRef(get)) !== ref) {
      log("This tag is outside the latest stable release. Skipping deployment.");
      return "superseded";
    }
    const peeledRef = `${ref}^{}`;
    const output = await run(
      "git",
      ["ls-remote", "--exit-code", repositoryUrl, ref, peeledRef],
      gitOptions,
    );
    const refs = new Map(
      output.split("\n").map((line) => {
        const [objectSha, name] = line.split("\t");
        return [name, objectSha];
      }),
    );
    if (!refs.has(ref) || (refs.get(peeledRef) ?? refs.get(ref)) !== sha) {
      throw new Error("Release tag does not match the tested commit");
    }

    temporary = await mkdtemp(path.join(tmpdir(), "openci-functions-cd-"));
    const credentialFile = path.join(temporary, "service-account.json");
    await writeFile(credentialFile, credentialText, { mode: 0o600, flag: "wx" });
    const configurationFile = path.join(root, "firebase/firebase.functions-cd.local.json");
    for (const [file, contents] of [
      [path.join(root, `firebase/.env.${projectId}`), functionsEnvironment],
      [
        path.join(root, `firebase/dart_functions/.env.${projectId}`),
        plannerDotenv(values, invoker),
      ],
      [configurationFile, JSON.stringify(configuration)],
    ]) {
      await writeFile(file, contents, { mode: 0o600, flag: "wx" });
      createdFiles.push(file);
    }
    const childEnvironment = {
      ...environment,
      GOOGLE_APPLICATION_CREDENTIALS: credentialFile,
      XDG_CONFIG_HOME: path.join(temporary, "config"),
      CI: "true",
      FIREBASE_CLI_EXPERIMENTS: "dartfunctions",
      // The CLI probes the default App Engine account even when every function
      // specifies a runtime identity. Google Cloud checks each actual deployment.
      FIREBASE_SKIP_INFORMATIONAL_IAM: "true",
    };
    delete childEnvironment[credentialVariable];
    delete childEnvironment[environmentVariable];
    delete childEnvironment.FIREBASE_TOKEN;
    const firebase = (...args) =>
      run(
        "npm",
        [
          "exec",
          "--yes",
          `--package=firebase-tools@${firebaseToolsVersion}`,
          "--",
          "firebase",
          ...args,
          "--config",
          configurationFile,
          "--project",
          projectId,
          "--non-interactive",
        ],
        { cwd: root, env: childEnvironment },
      );
    log(`Migrating the production database for ${record.tag} (${sha}).`);
    await deploySqlSchema({
      release: sql,
      send: (options) => send({ ...options, headers: { "x-goog-user-project": projectId } }),
      wait,
      checkConnectors: () => firebase("deploy", "--only", sql.targets, "--dry-run"),
      beginUpdate: () => {
        startedDeployment = true;
      },
      migrate:
        migrate ?? (async (statements) => migrateDatabase(statements, await auth.getClient())),
      log,
    });
    log(`Deploying the SQL Connect connectors for ${record.tag}.`);
    await firebase("deploy", "--only", sql.targets);
    log(`Deploying the guest executor before the dispatcher for ${record.tag}.`);
    await firebase("deploy", "--only", "functions:openci:startBuildGuest");
    log(`Deploying TypeScript and Dart Functions for ${record.tag}.`);
    await firebase("deploy", "--only", "functions:openci,functions:openci-planner");
    await smokeCheck(values.PROCESS_WEBHOOK_TASK_URL, invoker, send, get);
    await send({
      url: uploadUrl(successObject),
      method: "POST",
      headers: { "content-type": "application/json" },
      data: JSON.stringify({ ...record, completedAt: new Date().toISOString() }),
    });
    finishedDeployment = true;
    log(`SQL Connect and Functions deployed successfully for ${record.tag} (${sha}).`);
    return "deployed";
  } finally {
    try {
      for (const file of createdFiles) await rm(file, { force: true });
      if (temporary) await rm(temporary, { recursive: true, force: true });
    } finally {
      if (!startedDeployment || finishedDeployment) {
        await send({
          url:
            `https://storage.googleapis.com/storage/v1/b/${lockBucket}/o/` +
            `${encodeURIComponent(lockObject)}?ifGenerationMatch=${generation}`,
          method: "DELETE",
        });
      } else {
        log(
          "Production lock retained. Inspect SQL Connect and Functions operations before recovery.",
        );
      }
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    await deployFunctions({
      root: path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../.."),
    });
  } catch {
    // Google SDK errors may include request headers. Do not print raw errors.
    console.error(
      "Firebase release CD failed. Check the preceding stage and production deployment lock.",
    );
    process.exitCode = 1;
  }
}
