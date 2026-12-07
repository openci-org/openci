export const orchardWorkerNameLabel = "org.cirruslabs.orchard.worker-name";

const linuxPlatform = {
  os: "linux",
  runtime: "vetu",
  arch: "amd64",
  slots: "org.openci.vetu-vms",
} as const;
const linuxMedium = {
  ...linuxPlatform,
  vm: { cpu: 2, memoryMiB: 8192, image: "base-linux" },
} as const;

export const orchardMachines = {
  "macos-latest": {
    os: "darwin",
    runtime: "tart",
    arch: "arm64",
    slots: "org.cirruslabs.tart-vms",
  },
  "linux-medium": linuxMedium,
  // Queued jobs and retries keep their stored labels. New plans accept only Linux Medium.
  "linux-small": linuxMedium,
  "linux-large": {
    ...linuxPlatform,
    vm: { cpu: 4, memoryMiB: 16384, image: "base-linux" },
  },
  "linux-latest": linuxMedium,
} as const;

export type WorkerMachine = keyof typeof orchardMachines;
export const workerMachines = Object.keys(orchardMachines) as WorkerMachine[];

export function isWorkerMachine(value: unknown): value is WorkerMachine {
  return typeof value === "string" && Object.hasOwn(orchardMachines, value);
}

export function isLinuxMachine(value: unknown): boolean {
  return isWorkerMachine(value) && orchardMachines[value].os === "linux";
}
