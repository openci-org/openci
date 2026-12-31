import { Buffer } from "node:buffer";
import { githubApp } from "../_shared/github.ts";
import type { Repo, Source } from "../_shared/github_build.ts";
import type { Claim, Sql } from "./build.ts";

export type Step = {
  argv: string[];
  cwd?: string;
  environment?: Record<string, string>;
  fetch?: Repo;
  useSecrets?: true;
};

export type Secret = { name: string; value: string };

// The SDK reads these values from Platform.environment. Do not modify the
// shared environment used by pub get or put credentials in the step list.
export function stepEnvironment(step: Step, rows: Secret[]) {
  const masks = new Set<string>();
  if (!rows.length) return { environment: step.environment, masks };
  if (!step.useSecrets) throw new Error("Unexpected workflow secrets");

  // Bound the work per log frame. Never run with a partial set of masks.
  function addMask(value: string) {
    if (masks.add(value).size > 1024) {
      throw new Error("Too many workflow secret masks");
    }
  }

  const environment: Record<string, string> = Object.create(null);
  Object.assign(environment, step.environment);
  for (const { name, value } of rows) {
    if (Object.hasOwn(environment, name) || !value) {
      throw new Error("Invalid workflow secret");
    }
    environment[name] = value;
    addMask(value);
    // Commands may escape or encode credentials, or prefix each output line.
    addMask(JSON.stringify(value).slice(1, -1));
    addMask(encodeURIComponent(value));
    const bytes = Buffer.from(value, "utf8");
    addMask(bytes.toString("base64"));
    addMask(bytes.toString("base64url"));
    for (const [line] of value.matchAll(/[^\r\n]+/g)) addMask(line);
  }
  return { environment, masks };
}

// A manual build keeps its original argv. A GitHub build is runnable only
// while this exact installation and repository are enabled for this team.
export async function workflowSteps(sql: Sql, claim: Claim): Promise<Step[]> {
  const [job] =
    await sql`select j.repository_full_name,j.run_number,b.checkout_sha,b.workflow_path,
    b.base_sha,b.flutter_version,e.installation_id,e.repository_id,e.source,e.host,e.app_id
    from public.build_jobs j left join private.github_builds b on b.job_id=j.id
    left join private.active_events e on b.delivery_id=e.delivery_id and e.team_id=j.team_id
      and b.machine=${claim.machine} and private.workflow_enabled(e,b.workflow_path,b.machine)
    where j.id=${claim.job_id} and j.team_id=${claim.team_id}`;
  if (!job) throw new Error("Build no longer exists");
  if (!job.repository_full_name) {
    return claim.commands.map((argv) => ({ argv }));
  }
  const { web, host, appId } = githubApp();
  if (job.host !== host || String(job.app_id) !== appId) {
    throw new Error("Repository access expired");
  }
  const repo = {
    fullName: job.repository_full_name,
    repositoryId: Number(job.repository_id),
    installationId: Number(job.installation_id),
  };
  const [owner, name] = repo.fullName.split("/");
  const source: Source = job.source;
  const runNumber = Number(job.run_number);
  const context = {
    schemaVersion: 1,
    repository: { owner, name, githubBaseUrl: web },
    jobId: claim.job_id,
    runId: claim.run_id,
    runNumber,
    checkoutSha: job.checkout_sha,
    ...(source.pullNumber === null
      ? { event: "push", branch: source.branch, commitSha: source.headSha }
      : {
        event: "pull_request",
        number: source.pullNumber,
        baseBranch: source.branch,
        headBranch: source.headBranch,
        headSha: source.headSha,
        baseSha: job.base_sha,
      }),
  };
  const mac = claim.machine === "macos-latest";
  const home = mac ? "/Users/admin" : "/home/admin";
  const cwd = home + "/openci-build";
  const flutter = home + "/fvm/" +
    (job.flutter_version ? "versions/" + job.flutter_version : "default");
  const android = "/opt/android-sdk";
  const java = "/usr/lib/jvm/java-17-openjdk-amd64";
  const environment = {
    CI: "true",
    FVM_CACHE_PATH: home + "/fvm",
    FLUTTER_ROOT: flutter,
    HOME: home,
    ...(mac ? { LANG: "en_US.UTF-8" } : {
      ANDROID_HOME: android,
      ANDROID_SDK_ROOT: android,
      JAVA_HOME: java,
      // Leave room for Flutter, Kotlin and the OS on an 8 GiB VM.
      GRADLE_OPTS: "-Dorg.gradle.jvmargs=-Xmx3g",
    }),
    PATH: [
      flutter + "/bin",
      home + "/.pub-cache/bin",
      ...(mac ? ["/opt/homebrew/bin"] : [
        android + "/emulator",
        android + "/platform-tools",
        android + "/cmdline-tools/latest/bin",
        java + "/bin",
      ]),
      "/usr/local/bin",
      "/usr/bin",
      "/bin",
      ...(mac ? ["/usr/sbin", "/sbin"] : []),
    ].join(":"),
    OPENCI_BUILD_JOB_ID: claim.job_id,
    OPENCI_RUN_ID: claim.run_id,
    OPENCI_RUN_NUMBER: String(runNumber),
    OPENCI_CONTEXT: JSON.stringify(context),
  };
  // Git never stores the token in remote.origin.url or the working tree.
  // Fetch before checkout so repository code cannot observe the credential.
  return [
    { argv: ["git", "init", "--quiet", cwd] },
    {
      cwd,
      argv: [
        "git",
        "remote",
        "add",
        "origin",
        web + "/" + repo.fullName + ".git",
      ],
    },
    {
      cwd,
      fetch: repo,
      argv: [
        "git",
        "-c",
        "credential.helper=",
        "-c",
        "http.followRedirects=false",
        "--config-env=http.extraHeader=GIT_AUTH_HEADER",
        "fetch",
        "--no-tags",
        "--depth=1",
        "origin",
        job.checkout_sha,
      ],
    },
    { cwd, argv: ["git", "checkout", "--detach", job.checkout_sha] },
    { cwd, environment, argv: [flutter + "/bin/flutter", "pub", "get"] },
    {
      cwd,
      environment,
      useSecrets: true,
      argv: [flutter + "/bin/dart", "run", job.workflow_path],
    },
  ];
}
