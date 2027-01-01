import { Buffer } from "node:buffer";
import { createHash, randomBytes } from "node:crypto";
import { githubApp, permitsBuild } from "../_shared/github.ts";
import { workflowRoot } from "../_shared/workflow_path.ts";
import {
  previewDir,
  type PreviewTarget,
  previewTarget,
} from "../_shared/hosting_preview.ts";
import {
  forkWorkflows,
  releaseWorkflows,
  type Repo,
  type Source,
} from "../_shared/github_build.ts";
import type { Claim, Sql } from "./build.ts";
import { qrDir, type QrTarget, qrTarget } from "./qr_output.ts";

export type Step = {
  argv: string[];
  stdin?: string;
  golden?: true;
  cwd?: string;
  environment?: Record<string, string>;
  fetch?: Repo | "anonymous";
  livePush?: { source: Source; path: string };
  previewPull?: Source;
  useSecrets?: true;
  lightning?: true;
  preview?: PreviewTarget;
  qr?: QrTarget;
};

export type Secret = { name: string; value: string };

// Fetch the Vault values and pin their versions in one database snapshot.
// A bearer is independent of the worker's lease owner and never stored in PG.
async function secretEnvironment(sql: Sql, claim: Claim, step: Step) {
  if (!step.useSecrets) return stepEnvironment(step, []);
  const { job_id, run_id, owner } = claim;
  const url = Deno.env.get("BUILD_CACHE_URL");
  async function withoutCache() {
    return stepEnvironment(
      step,
      await sql<Secret[]>`select * from
      private.build_secrets(${job_id},${run_id},${owner})`,
    );
  }
  if (!step.lightning || !url?.startsWith("https://")) return withoutCache();
  const token = randomBytes(32).toString("hex");
  const hash = createHash("sha256").update(token).digest("hex");
  const session = await sql.begin(
    "isolation level repeatable read",
    async (tx) => {
      const [grant] = await tx`select private.issue_build_cache(
      ${job_id},${run_id},${owner},${hash}) as issued`;
      const rows = await tx<Secret[]>`select * from
      private.build_secrets(${job_id},${run_id},${owner})`;
      return { issued: grant.issued, rows };
    },
  ).catch((error) => {
    // A heartbeat can update the same lease after the snapshot was taken.
    if (error.code === "40001") return null;
    throw error;
  });
  if (!session) return withoutCache();
  const result = stepEnvironment(step, session.rows);
  if (session.issued) {
    const digest = Deno.env.get(
      claim.machine === "macos-latest"
        ? "LIGHTNING_IOS_SHA256"
        : "LIGHTNING_APK_SHA256",
    );
    result.environment = {
      ...result.environment,
      OPENCI_CACHE_BACKEND: "supabase",
      OPENCI_CACHE_URL: url,
      OPENCI_CACHE_TOKEN: token,
      ...(digest ? { OPENCI_LIGHTNING_SHA256: digest } : {}),
    };
    result.masks.add(token);
    result.masks.add(Buffer.from(token).toString("base64"));
  }
  return result;
}

export async function workflowEnvironment(sql: Sql, claim: Claim, step: Step) {
  const result = await secretEnvironment(sql, claim, step);
  if (!step.useSecrets && !step.golden) return result;
  const url = Deno.env.get("BUILD_ARTIFACT_URL");
  if (!url?.startsWith("https://")) {
    if (step.golden) throw new Error("Golden transfers disabled");
    return result;
  }
  const token = randomBytes(32).toString("hex");
  const [lease] = await sql`select * from private.issue_artifacts(
    ${claim.run_id},${claim.owner},${
    createHash("sha256").update(token).digest("hex")
  })`;
  if (!lease || !!lease.golden !== !!step.golden) {
    throw new Error("Artifact lease expired");
  }
  result.environment = {
    ...result.environment,
    OPENCI_ARTIFACT_TOKEN: token,
    OPENCI_ARTIFACT_URL: url,
    ...(lease.golden
      ? {
        OPENCI_GOLDEN_PACKAGE: lease.package,
        OPENCI_GOLDEN_FLUTTER: lease.flutter ?? "",
      }
      : {}),
  };
  result.masks.add(token);
  result.masks.add(Buffer.from(token).toString("base64"));
  return result;
}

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
  if (claim.commands[0]?.[0] === "genuineci-golden") {
    const stdin = Deno.env.get("GOLDEN_STEP_SOURCE");
    if (!stdin || claim.machine !== "linux-medium") {
      throw new Error("Golden renderer unavailable");
    }
    const script = "/home/admin/genuineci-golden.dart";
    return [
      {
        argv: ["/usr/bin/dd", "of=" + script, "status=none", "oflag=excl"],
        stdin,
      },
      { argv: ["/home/admin/fvm/default/bin/dart", script], golden: true },
    ];
  }
  const [job] =
    await sql`select j.repository_full_name,j.run_number,j.workflow_name,b.checkout_sha,b.workflow_path,
    b.base_sha,b.flutter_version,e.installation_id,e.repository_id,e.source,e.host,e.app_id
    from public.build_jobs j left join private.github_builds b on b.job_id=j.id
    left join private.active_events e on b.delivery_id=e.delivery_id and e.team_id=j.team_id
      and b.machine=${claim.machine} and private.workflow_enabled(e,b.workflow_path,b.machine)
    where j.id=${claim.job_id} and j.team_id=${claim.team_id}`;
  if (!job) throw new Error("Build no longer exists");
  if (!job.repository_full_name) {
    return claim.commands.map((argv) => ({ argv }));
  }
  const { web, host } = githubApp();
  const repo = {
    appId: String(job.app_id),
    teamId: claim.team_id,
    fullName: job.repository_full_name,
    repositoryId: Number(job.repository_id),
    installationId: Number(job.installation_id),
  };
  if (job.host !== host || !permitsBuild(repo)) {
    throw new Error("Repository access expired");
  }
  const [owner, name] = repo.fullName.split("/");
  const source: Source = job.source;
  if (
    source.releaseId !== undefined && (
      !releaseWorkflows(repo).includes(job.workflow_path) ||
      source.pullNumber !== null ||
      job.checkout_sha !== source.headSha
    )
  ) throw new Error("Release workflow unavailable");
  const runNumber = Number(job.run_number);
  const context = {
    schemaVersion: 1,
    repository: { owner, name, githubBaseUrl: web },
    jobId: claim.job_id,
    runId: claim.run_id,
    runNumber,
    checkoutSha: job.checkout_sha,
    ...(source.releaseId !== undefined
      ? {
        event: "push",
        branch: "refs/tags/" + source.branch,
        tagName: source.branch,
        commitSha: source.headSha,
      }
      : source.pullNumber === null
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
  const root = workflowRoot(job.workflow_path);
  if (!root) throw new Error("Invalid workflow path");
  const preview = mac
    ? undefined
    : previewTarget(host, repo.fullName, job.workflow_path, source);
  const qr = preview
    ? undefined
    : qrTarget(repo, source, job.workflow_path, job.workflow_name, runNumber);
  const fork = source.forkRepositoryId !== undefined;
  if (
    fork && (mac || source.pullNumber === null ||
      !/^[0-9a-f]{40}$/.test(job.base_sha) ||
      !forkWorkflows().includes(job.workflow_path))
  ) throw new Error("Fork workflow unavailable");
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
      ...(mac ? [home + "/.shorebird/bin", "/opt/homebrew/bin"] : [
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
      fetch: fork ? "anonymous" : repo,
      ...(claim.live_site
        ? { livePush: { source, path: job.workflow_path } }
        : {}),
      ...(preview ? { previewPull: source } : {}),
      ...(fork ? { environment: { GIT_TERMINAL_PROMPT: "0" } } : {}),
      argv: [
        "git",
        "-c",
        "credential.helper=",
        "-c",
        "http.followRedirects=false",
        ...(fork ? [] : ["--config-env=http.extraHeader=GIT_AUTH_HEADER"]),
        "fetch",
        "--no-tags",
        "--depth=1",
        "origin",
        job.checkout_sha,
        ...(fork ? [job.base_sha] : []),
      ],
    },
    { cwd, argv: ["git", "checkout", "--detach", job.checkout_sha] },
    // Keep the code under test at the verified merge, but run the same
    // trusted workflow tree the planner saw, including its relative imports.
    ...(fork
      ? [{
        cwd,
        argv: [
          "git",
          "restore",
          "--source=" + job.base_sha,
          "--worktree",
          "--",
          root,
        ],
      }]
      : []),
    { cwd, environment, argv: [flutter + "/bin/flutter", "pub", "get"] },
    ...(preview ? [{ argv: ["/usr/bin/mkdir", "-m", "700", previewDir] }] : []),
    {
      cwd,
      ...(preview ? { preview } : {}),
      ...(qr ? { qr } : {}),
      environment: {
        ...environment,
        // Empty means skip publication. Leave unapproved same-repository
        // PRs unset so postQrCode reports the missing operator grant.
        ...(preview || qr || fork || source.pullNumber === null
          ? {
            OPENCI_PR_QR_OUTPUT: preview ? previewDir : qr ? qrDir : "",
          }
          : {}),
        OPENCI_FAD_PR_OUTPUT: "",
      },
      ...(fork ? {} : { useSecrets: true as const }),
      ...(!fork && source.pullNumber !== null &&
          Deno.env.get("LIGHTNING_WORKFLOWS")?.split(",").includes(
            job.workflow_path,
          )
        ? { lightning: true as const }
        : {}),
      argv: [flutter + "/bin/dart", "run", job.workflow_path],
    },
  ];
}
