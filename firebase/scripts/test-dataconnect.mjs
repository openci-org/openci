import { execFileSync } from "node:child_process";
import { cp, mkdir, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { firebaseToolsVersion } from "./deploy-functions.mjs";

const root = fileURLToPath(new URL("../../", import.meta.url));
const temporary = await mkdtemp(path.join(tmpdir(), "openci-sql-connect-test-"));
try {
  // The emulator writes SDKs relative to its config. Test the committed SDKs
  // against the tagged operations without regenerating the deployment inputs.
  const firebase = path.join(temporary, "firebase");
  await mkdir(firebase);
  const source = path.join(firebase, "dataconnect");
  await cp(path.join(root, "firebase/dataconnect"), source, { recursive: true });
  execFileSync(
    "npm",
    [
      "exec",
      "--yes",
      `--package=firebase-tools@${firebaseToolsVersion}`,
      "--",
      "firebase",
      "emulators:exec",
      "--config",
      path.join(source, "firebase.json"),
      "--only",
      "dataconnect",
      "--project",
      "demo-openci",
      "node --test --test-concurrency=1 firebase/dataconnect/test/*.test.mjs",
    ],
    { cwd: root, stdio: "inherit" },
  );
} finally {
  await rm(temporary, { recursive: true, force: true });
}
