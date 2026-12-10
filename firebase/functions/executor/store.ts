import { randomUUID } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
import { getApp, getApps, initializeApp, type App } from "firebase-admin/app";
import {
  getDataConnect,
  type ConnectorConfig,
  type DataConnect,
} from "firebase-admin/data-connect";
import * as sdk from "@openci/dispatch-admin";
import { identity, type CheckoutPlan, type Dispatch, type Outcome } from "./model.js";
import { configuredConnector } from "../data_connect_config.js";

export function resolveExecutionContext(data: sdk.GetBuildExecutorContextData) {
  const connection = data.repositoryConnection ?? data.connection;
  return { ...data, connection: connection?.status === "active" ? connection : undefined };
}

export function isolatedConnector(config: ConnectorConfig, app: App = getApp()): DataConnect {
  // firebase-admin 14.5 caches by location/service, without the connector ID.
  const name = `${app.name}:executor:${config.connector}`;
  const isolated =
    getApps().find((candidate) => candidate.name === name) ?? initializeApp(app.options, name);
  return getDataConnect(configuredConnector(config), isolated);
}

export class ExecutionStore {
  constructor(readonly dc: DataConnect) {}
  async withPullRequestCommentLease(
    id: string,
    signal: AbortSignal,
    work: (renew: () => Promise<void>) => Promise<void>,
  ): Promise<void> {
    const lease = { id, owner: randomUUID() };
    for (let wait = 250; ; wait = Math.min(wait * 2, 2000)) {
      signal.throwIfAborted();
      if ((await sdk.claimPullRequestQrComment(this.dc, lease)).data.acquired === 1) break;
      await delay(wait, undefined, { signal });
    }
    const renew = async () => {
      signal.throwIfAborted();
      const started = Date.now();
      const { data } = await sdk.renewPullRequestQrComment(this.dc, lease);
      // Keep at least 15 seconds of the 60-second server lease for a GitHub
      // write, which has a 10-second transport timeout.
      if (data.renewed !== 1 || Date.now() - started >= 45000)
        throw new Error("Pull request comment lease expired");
      signal.throwIfAborted();
    };
    // A failed or interrupted write can still reach GitHub. Leave that writer's
    // lease to expire before another attempt reconciles the comment.
    await work(renew);
    await sdk.releasePullRequestQrComment(this.dc, lease);
  }
  async read(id: string, jobId: string) {
    return (await sdk.getBuildExecution(this.dc, { id, jobId, runId: `run-${id}` })).data;
  }
  async pullRequestCommentExecution(jobId: string, dispatchId: string) {
    const { job, latest, latestForHead, recordings } = (
      await sdk.getPullRequestCommentExecution(this.dc, { jobId, runId: `run-${dispatchId}` })
    ).data;
    const current =
      latestForHead &&
      typeof latestForHead === "object" &&
      "id" in latestForHead &&
      latestForHead.id === latest?.id;
    return { job, latest: current ? latest : null, recordings };
  }
  async saveRecording(input: sdk.SaveBuildRunRecordingVariables) {
    await sdk.saveBuildRunRecording(this.dc, input);
  }
  async pullRequestFailureLog(jobId: string, runId: string) {
    return (await sdk.getPullRequestFailureLog(this.dc, { jobId, runId })).data.run;
  }
  async claim(id: string, executorId: string, executionName: string, timeoutSeconds: number) {
    return (
      (await sdk.claimBuildJobExecution(this.dc, { id, executorId, executionName, timeoutSeconds }))
        .data.acquired === 1
    );
  }
  async context(
    teamId: string,
    installationId: string,
    appId: string,
    apiBaseUrl: string,
    repositoryId?: string | null,
    retryJobId?: string,
  ) {
    return resolveExecutionContext(
      (
        await sdk.getBuildExecutorContext(this.dc, {
          teamId,
          installationId,
          appId,
          apiBaseUrl,
          repositoryId,
          retryJobId,
        })
      ).data,
    );
  }
  async configure(
    dispatch: Dispatch,
    executorId: string,
    selfHosted = false,
    checkout?: CheckoutPlan,
  ): Promise<number> {
    if (selfHosted) {
      try {
        await sdk.startSelfHostedBuildExecution(this.dc, {
          id: dispatch.id,
          jobId: dispatch.jobId,
          teamId: identity(dispatch).teamId,
          executorId,
        });
      } catch {
        // Resolve a duplicate or lost acknowledgement without replacing a run.
        const state = await this.read(dispatch.id, dispatch.jobId);
        if (
          !state.run ||
          state.run.id !== dispatch.runId ||
          state.dispatch?.executorId !== executorId ||
          state.dispatch.state !== "running" ||
          state.dispatch.finishedAt ||
          !state.dispatch.deadlineAt ||
          Date.parse(state.dispatch.deadlineAt) <= Date.now() ||
          state.job?.latestRunId !== dispatch.runId ||
          state.job.status !== "IN_PROGRESS" ||
          state.job.workerHost !== identity(dispatch).workerHost
        )
          throw new Error("Self-hosted run initialization failed");
      }
    }
    try {
      await sdk.configureBuildExecutionRun(this.dc, {
        id: dispatch.id,
        jobId: dispatch.jobId,
        executorId,
        ...(checkout?.event === "pull_request" && {
          pullRequestBaseSha: checkout.baseSha,
          pullRequestBaseBranch: checkout.baseBranch,
          pullRequestMergeSha: checkout.checkoutSha,
        }),
      });
    } catch {
      /* Reconcile an ambiguous acknowledgement; never increment twice. */
    }
    const state = await this.read(dispatch.id, dispatch.jobId);
    if (
      !state.run?.runNumber ||
      state.dispatch?.executorId !== executorId ||
      state.job?.latestRunId !== dispatch.runId ||
      (checkout?.event === "pull_request" &&
        (state.dispatch.pullRequestBaseSha !== checkout.baseSha ||
          state.dispatch.pullRequestBaseBranch !== checkout.baseBranch ||
          (state.dispatch.pullRequestMergeSha ?? null) !== checkout.checkoutSha))
    )
      throw new Error("Run configuration failed");
    const runNumber = Number(state.run.runNumber);
    if (!Number.isSafeInteger(runNumber) || runNumber < 1) throw new Error("Invalid run number");
    return runNumber;
  }
  async prepareGuest(input: sdk.PrepareBuildGuestVariables) {
    await sdk.prepareBuildGuest(this.dc, input);
  }
  async beginGuestWorkflow(input: sdk.BeginGuestWorkflowVariables) {
    await sdk.beginGuestWorkflow(this.dc, input);
  }
  async finishGuest(input: sdk.FinishGuestBuildVariables) {
    await sdk.finishGuestBuild(this.dc, input);
  }
  async heartbeat(id: string, executorId: string) {
    return (await sdk.heartbeatBuildExecution(this.dc, { id, executorId })).data.updated === 1;
  }
  async vmRequested(id: string, executorId: string) {
    await sdk.markBuildVmRequested(this.dc, { id, executorId });
  }
  async check(id: string, checkRunId: string | null, previousCheckRunId?: string | null) {
    await sdk.recordBuildExecutionCheck(this.dc, { id, checkRunId, previousCheckRunId });
  }
  async completedCheck(id: string, jobId: string, runId: string, checkRunId: string) {
    await sdk.recordCompletedPullRequestCheck(this.dc, { id, jobId, runId, checkRunId });
  }
  async result(
    id: string,
    executorId: string,
    outcome: Outcome,
    failureSummary: string | null = null,
  ) {
    return (
      (await sdk.recordBuildExecutionResult(this.dc, { id, executorId, outcome, failureSummary }))
        .data.updated === 1
    );
  }
  async recoverable() {
    return (await sdk.getRecoverableBuildExecutions(this.dc)).data.dispatches;
  }
  async finishedForVms(vmNames: string[]) {
    return (await sdk.getFinishedBuildExecutionsForVms(this.dc, { vmNames })).data.dispatches;
  }
  async acquireCleanup(id: string, owner: string) {
    return (await sdk.acquireBuildExecutionCleanup(this.dc, { id, owner })).data.acquired === 1;
  }
  async vmDeleted(id: string, owner: string) {
    await sdk.confirmBuildVmDeleted(this.dc, { id, owner });
  }
  async complete(id: string, jobId: string, owner: string) {
    await sdk.completeBuildExecution(this.dc, { id, jobId, owner });
  }
  async secrets(teamId: string) {
    return (await sdk.getBuildExecutionSecrets(this.dc, { teamId })).data.secrets;
  }
}
