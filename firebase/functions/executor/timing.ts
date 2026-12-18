import { info } from "firebase-functions/logger";
import type { Dispatch } from "./model.js";

type Phase =
  | "claim"
  | "verify_checkout"
  | "admission"
  | "start_check"
  | "request_vm"
  | "create_vm"
  | "wait_for_vm"
  | "boot_guest"
  | "workflow_handoff"
  | "record_result"
  | "cleanup";

// A timer belongs to a single invocation. Only compare wall clocks across
// requests. The reservation and claim times are assigned by SQL Connect.
export function buildTimer(dispatch: Dispatch, start: number) {
  let previous = start;
  return (phase: Phase, step?: "checkout" | "run_workflow" | "update_goldens", stepMs?: number) => {
    const end = performance.now();
    // Never serialize the dispatch, callback body or shell command.
    info("Build timing", {
      jobId: dispatch.jobId,
      dispatchId: dispatch.id,
      runId: dispatch.runId,
      checkRunId: dispatch.checkRunId,
      phase,
      at: new Date().toISOString(),
      durationMs: Math.round(end - previous),
      ...(phase === "claim" && { reservedAt: dispatch.createdAt, claimedAt: dispatch.startedAt }),
      ...(phase === "cleanup" && { resultAt: dispatch.resultAt }),
      ...(step && { guestStep: step, guestStepMs: stepMs }),
    });
    previous = end;
  };
}
