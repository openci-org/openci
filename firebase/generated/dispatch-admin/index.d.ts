import {
  ConnectorConfig,
  DataConnect,
  OperationOptions,
  ExecuteOperationResponse,
} from "firebase-admin/data-connect";

export const connectorConfig: ConnectorConfig;

export type TimestampString = string;
export type UUIDString = string;
export type Int64String = string;
export type DateString = string;

export interface AcknowledgeBuildJobCancellationData {
  buildJob_updateMany: number;
}

export interface AcknowledgeBuildJobCancellationVariables {
  jobId: string;
  retryCount: number;
}

export interface AcquireBuildDispatchLaunchData {
  acquired: number;
}

export interface AcquireBuildDispatchLaunchVariables {
  id: string;
  owner: string;
}

export interface AcquireBuildDispatchSchedulerData {
  acquired: number;
}

export interface AcquireBuildDispatchSchedulerVariables {
  owner: string;
}

export interface AcquireBuildExecutionCleanupData {
  acquired: number;
}

export interface AcquireBuildExecutionCleanupVariables {
  id: string;
  owner: string;
}

export interface AcquireQueuedBuildCheckData {
  buildJob_updateMany: number;
}

export interface AcquireQueuedBuildCheckVariables {
  jobId: string;
  owner: string;
  runNumber: Int64String;
}

export interface BeginGuestWorkflowData {
  buildJobDispatch_updateMany: number;
  buildStep_updateMany: number;
  buildStep_insert: BuildStep_Key;
}

export interface BeginGuestWorkflowVariables {
  id: string;
  jobId: string;
  executorId: string;
  checkout: string;
  durationMs: Int64String;
}

export interface BillingAccount_Key {
  teamId: string;
  __typename?: "BillingAccount_Key";
}

export interface BillingAdmission_Key {
  id: string;
  __typename?: "BillingAdmission_Key";
}

export interface BillingCardSetup_Key {
  teamId: string;
  __typename?: "BillingCardSetup_Key";
}

export interface BillingCheckoutCreation_Key {
  idempotencyKey: string;
  __typename?: "BillingCheckoutCreation_Key";
}

export interface BillingCustomerCreation_Key {
  teamId: string;
  __typename?: "BillingCustomerCreation_Key";
}

export interface BillingExecution_Key {
  runId: string;
  __typename?: "BillingExecution_Key";
}

export interface BillingMonthlyCredit_Key {
  teamId: string;
  month: DateString;
  reference: string;
  __typename?: "BillingMonthlyCredit_Key";
}

export interface BillingMonthlyStatementRun_Key {
  teamId: string;
  month: DateString;
  runId: string;
  __typename?: "BillingMonthlyStatementRun_Key";
}

export interface BillingMonthlyStatement_Key {
  teamId: string;
  month: DateString;
  __typename?: "BillingMonthlyStatement_Key";
}

export interface BillingPeriod_Key {
  id: string;
  __typename?: "BillingPeriod_Key";
}

export interface BillingStripeEvent_Key {
  eventId: string;
  __typename?: "BillingStripeEvent_Key";
}

export interface BillingStripeState_Key {
  teamId: string;
  __typename?: "BillingStripeState_Key";
}

export interface BillingTeamDeletion_Key {
  teamId: string;
  __typename?: "BillingTeamDeletion_Key";
}

export interface BuildDispatchScheduler_Key {
  id: string;
  __typename?: "BuildDispatchScheduler_Key";
}

export interface BuildJobDispatch_Key {
  id: string;
  __typename?: "BuildJobDispatch_Key";
}

export interface BuildJob_Key {
  id: string;
  __typename?: "BuildJob_Key";
}

export interface BuildLog_Key {
  runId: string;
  sequence: Int64String;
  __typename?: "BuildLog_Key";
}

export interface BuildRunRecording_Key {
  runId: string;
  slot: number;
  __typename?: "BuildRunRecording_Key";
}

export interface BuildRun_Key {
  id: string;
  __typename?: "BuildRun_Key";
}

export interface BuildStep_Key {
  runId: string;
  stepId: string;
  __typename?: "BuildStep_Key";
}

export interface CancelUnstartedBuildDispatchData {
  buildJobDispatch_updateMany: number;
}

export interface CancelUnstartedBuildDispatchVariables {
  jobId: string;
}

export interface ClaimBuildJobExecutionData {
  buildJob_updateMany: number;
  acquired: number;
}

export interface ClaimBuildJobExecutionVariables {
  id: string;
  executorId: string;
  executionName: string;
  timeoutSeconds?: number;
}

export interface ClaimPullRequestQrCommentData {
  acquired?: number | null;
}

export interface ClaimPullRequestQrCommentVariables {
  id: string;
  owner: string;
}

export interface CompleteBuildDispatchRetryJobData {
  buildJob_updateMany: number;
}

export interface CompleteBuildDispatchRetryJobVariables {
  jobId: string;
}

export interface CompleteBuildExecutionData {
  buildJob_updateMany: number;
  completed: number;
  buildRun_updateMany: number;
  buildStep_updateMany: number;
  buildJobDispatch_updateMany: number;
}

export interface CompleteBuildExecutionVariables {
  id: string;
  jobId: string;
  owner: string;
}

export interface ConfigureBuildExecutionRunData {
  buildJob_updateMany: number;
  buildRun_updateMany: number;
}

export interface ConfigureBuildExecutionRunVariables {
  id: string;
  jobId: string;
  executorId: string;
  pullRequestBaseSha?: string | null;
  pullRequestBaseBranch?: string | null;
  pullRequestMergeSha?: string | null;
}

export interface ConfirmBuildVmDeletedData {
  buildJobDispatch_updateMany: number;
}

export interface ConfirmBuildVmDeletedVariables {
  id: string;
  owner: string;
}

export interface ConsumeBuildDispatchRetryData {
  buildDispatchScheduler_updateMany: number;
}

export interface ConsumeBuildDispatchRetryVariables {
  taskId: string;
}

export interface CreateGoldenJobData {
  buildJob_insert: BuildJob_Key;
}

export interface CreateGoldenJobVariables {
  id: string;
  teamId: string;
  uid: string;
  connectionId: string;
  owner: string;
  repo: string;
  repositoryId: Int64String;
  sha: string;
  package: string;
  base?: string | null;
  flutter?: string | null;
}

export interface ExpireUnstartedBuildDispatchesData {
  buildJobDispatch_updateMany: number;
}

export interface FinishGuestBuildData {
  buildJobDispatch_updateMany: number;
  buildStep_updateMany: number;
}

export interface FinishGuestBuildVariables {
  id: string;
  jobId: string;
  executorId: string;
  step: string;
  durationMs: Int64String;
  outcome: string;
  stepSucceeded: boolean;
  failureSummary?: string | null;
}

export interface GetActiveBuildDispatchesData {
  dispatches: ({
    id: string;
    jobId: string;
    teamId?: string | null;
    activeJobId?: string | null;
    vmName: string;
    runsOn?: string | null;
    orchardWorker?: string | null;
    cpu: number;
    memoryMiB: number;
    image: string;
    cloudRunJob: string;
    state: string;
    launchOwner?: string | null;
    launchLeaseUntil?: TimestampString | null;
    operationName?: string | null;
    executionName?: string | null;
    executorId?: string | null;
    runId?: string | null;
    checkRunId?: string | null;
    pullRequestBaseSha?: string | null;
    pullRequestBaseBranch?: string | null;
    pullRequestMergeSha?: string | null;
    startedAt?: TimestampString | null;
    heartbeatAt?: TimestampString | null;
    deadlineAt?: TimestampString | null;
    outcome?: string | null;
    failureSummary?: string | null;
    resultAt?: TimestampString | null;
    vmRequestedAt?: TimestampString | null;
    vmDeletedAt?: TimestampString | null;
    cleanupOwner?: string | null;
    cleanupLeaseUntil?: TimestampString | null;
    startDeadline: TimestampString;
    createdAt: TimestampString;
    updatedAt: TimestampString;
    finishedAt?: TimestampString | null;
  } & BuildJobDispatch_Key)[];
}

export interface GetBuildDispatchExclusionsData {
  waitingForCard?: unknown[] | null;
  dispatches: {
    jobId: string;
  }[];
}

export interface GetBuildDispatchStateData {
  job?: {
    id: string;
    status: string;
    retryCount: number;
    cancellationSyncPending: boolean;
    runsOn?: string | null;
    githubBaseUrl?: string | null;
    repositoryId?: Int64String | null;
  } & BuildJob_Key;
  dispatch?: {
    id: string;
    jobId: string;
    teamId?: string | null;
    activeJobId?: string | null;
    vmName: string;
    runsOn?: string | null;
    orchardWorker?: string | null;
    cpu: number;
    memoryMiB: number;
    image: string;
    cloudRunJob: string;
    state: string;
    launchOwner?: string | null;
    launchLeaseUntil?: TimestampString | null;
    operationName?: string | null;
    executionName?: string | null;
    executorId?: string | null;
    runId?: string | null;
    checkRunId?: string | null;
    pullRequestBaseSha?: string | null;
    pullRequestBaseBranch?: string | null;
    pullRequestMergeSha?: string | null;
    startedAt?: TimestampString | null;
    heartbeatAt?: TimestampString | null;
    deadlineAt?: TimestampString | null;
    outcome?: string | null;
    failureSummary?: string | null;
    resultAt?: TimestampString | null;
    vmRequestedAt?: TimestampString | null;
    vmDeletedAt?: TimestampString | null;
    cleanupOwner?: string | null;
    cleanupLeaseUntil?: TimestampString | null;
    startDeadline: TimestampString;
    createdAt: TimestampString;
    updatedAt: TimestampString;
    finishedAt?: TimestampString | null;
  } & BuildJobDispatch_Key;
}

export interface GetBuildDispatchStateVariables {
  jobId: string;
}

export interface GetBuildExecutionData {
  dispatch?: {
    id: string;
    jobId: string;
    teamId?: string | null;
    activeJobId?: string | null;
    vmName: string;
    runsOn?: string | null;
    orchardWorker?: string | null;
    cpu: number;
    memoryMiB: number;
    image: string;
    cloudRunJob: string;
    state: string;
    launchOwner?: string | null;
    launchLeaseUntil?: TimestampString | null;
    operationName?: string | null;
    executionName?: string | null;
    executorId?: string | null;
    runId?: string | null;
    checkRunId?: string | null;
    pullRequestBaseSha?: string | null;
    pullRequestBaseBranch?: string | null;
    pullRequestMergeSha?: string | null;
    startedAt?: TimestampString | null;
    heartbeatAt?: TimestampString | null;
    deadlineAt?: TimestampString | null;
    outcome?: string | null;
    failureSummary?: string | null;
    resultAt?: TimestampString | null;
    vmRequestedAt?: TimestampString | null;
    vmDeletedAt?: TimestampString | null;
    cleanupOwner?: string | null;
    cleanupLeaseUntil?: TimestampString | null;
    startDeadline: TimestampString;
    createdAt: TimestampString;
    updatedAt: TimestampString;
    finishedAt?: TimestampString | null;
    guestControlHash?: string | null;
    guestLogHash?: string | null;
    guestCommentHash?: string | null;
    guestCheckout?: string | null;
    guestPhase?: string | null;
  } & BuildJobDispatch_Key;
  job?: {
    id: string;
    teamId?: string | null;
    status: string;
    owner: string;
    repo: string;
    workflowName: string;
    workflowFileName: string;
    runsOn?: string | null;
    flutterVersion?: string | null;
    goldenSourceHash?: string | null;
    goldenPackage?: string | null;
    commitSha?: string | null;
    pullRequestNumber?: Int64String | null;
    branch?: string | null;
    installationId?: string | null;
    repositoryId?: Int64String | null;
    githubBaseUrl?: string | null;
    latestRunId?: string | null;
    workerHost?: string | null;
    runCount?: Int64String | null;
    retryCount: number;
    tagName?: string | null;
  } & BuildJob_Key;
  run?: {
    id: string;
    runNumber?: Int64String | null;
    lastLogSequence: Int64String;
    status: string;
    conclusion?: string | null;
  } & BuildRun_Key;
}

export interface GetBuildExecutionSecretsData {
  secrets: {
    name: string;
    secretVersionPath: string;
  }[];
}

export interface GetBuildExecutionSecretsVariables {
  teamId: string;
}

export interface GetBuildExecutionVariables {
  id: string;
  jobId: string;
  runId: string;
}

export interface GetBuildExecutorContextData {
  team?: {
    id: string;
  } & Team_Key;
  retryMerge?: {
    mergeSha?: string | null;
    baseSha?: string | null;
    baseBranch?: string | null;
  };
  connection?: {
    id: string;
    accountId: Int64String;
    accountLogin: string;
    status: string;
    repositoryId?: Int64String | null;
  } & GitHubConnection_Key;
  repositoryConnection?: {
    id: string;
    accountId: Int64String;
    accountLogin: string;
    status: string;
    repositoryId?: Int64String | null;
  } & GitHubConnection_Key;
  customer?: {
    stripeCustomerId?: string | null;
    livemode: boolean;
  };
  stripe?: {
    stripeCustomerId: string;
    livemode: boolean;
    stripeSubscriptionId?: string | null;
    subscriptionStatus: string;
    planId?: string | null;
    paidPeriodId?: string | null;
    paidPeriod?: {
      id: string;
      teamId: string;
      planId: string;
      periodType: string;
      startsAt: Int64String;
      endsAt: Int64String;
      allowanceSeconds?: Int64String | null;
    } & BillingPeriod_Key;
  };
}

export interface GetBuildExecutorContextVariables {
  teamId: string;
  installationId: Int64String;
  appId: Int64String;
  apiBaseUrl: string;
  repositoryId?: Int64String | null;
  retryJobId?: string;
}

export interface GetFinishedBuildExecutionsForVmsData {
  dispatches: ({
    id: string;
    vmName: string;
  } & BuildJobDispatch_Key)[];
}

export interface GetFinishedBuildExecutionsForVmsVariables {
  vmNames: string[];
}

export interface GetGoldenAccessData {
  member?: {
    id: Int64String;
  } & TeamMember_Key;
  repository?: {
    id: string;
    teamId: string;
    status: string;
    installationId: Int64String;
    repositoryName?: string | null;
    accountLogin: string;
  } & GitHubConnection_Key;
  recent?: {
    owner: string;
    repo: string;
    installationId?: string | null;
    commitSha?: string | null;
  };
  legacy: ({
    id: string;
    installationId: Int64String;
    accountLogin: string;
  } & GitHubConnection_Key)[];
}

export interface GetGoldenAccessVariables {
  teamId: string;
  uid: string;
  repositoryId: Int64String;
  appId: Int64String;
}

export interface GetGoldenJobData {
  job?: {
    teamId?: string | null;
    status: string;
    latestRunId?: string | null;
    goldenSourceHash?: string | null;
    goldenPackage?: string | null;
    commitSha?: string | null;
    flutterVersion?: string | null;
  };
  cardWait?: unknown[] | null;
}

export interface GetGoldenJobVariables {
  id: string;
}

export interface GetOldestQueuedBuildJobData {
  job?: {
    id: string;
    createdAt: Int64String;
    runsOn?: string | null;
  } & BuildJob_Key;
}

export interface GetOldestQueuedBuildJobVariables {
  excludedJobIds: string[];
  machines?: string[];
  sharedMachines?: string[];
  linuxRepositoryIds?: Int64String[];
}

export interface GetPendingBuildDispatchWorkData {
  queuedJob?: {
    id: string;
  } & BuildJob_Key;
  changedJob?: {
    id: string;
    status: string;
  } & BuildJob_Key;
}

export interface GetPendingBuildDispatchWorkVariables {
  sharedMachines?: string[];
  linuxRepositoryIds?: Int64String[];
}

export interface GetPullRequestCommentExecutionData {
  job?: {
    id: string;
    teamId?: string | null;
    status: string;
    owner: string;
    repo: string;
    workflowName: string;
    workflowFileName: string;
    runsOn?: string | null;
    flutterVersion?: string | null;
    goldenSourceHash?: string | null;
    goldenPackage?: string | null;
    commitSha?: string | null;
    pullRequestNumber?: Int64String | null;
    branch?: string | null;
    installationId?: string | null;
    repositoryId?: Int64String | null;
    githubBaseUrl?: string | null;
    latestRunId?: string | null;
    workerHost?: string | null;
    runCount?: Int64String | null;
    retryCount: number;
    workflowJobKey?: string | null;
    matrixLabel?: string | null;
  } & BuildJob_Key;
  latest?: {
    id: string;
    teamId?: string | null;
    runId?: string | null;
    checkRunId?: string | null;
    pullRequestBaseSha?: string | null;
    pullRequestBaseBranch?: string | null;
    pullRequestMergeSha?: string | null;
    resultAt?: TimestampString | null;
    updatedAt: TimestampString;
    outcome?: string | null;
    failureSummary?: string | null;
    createdAt: TimestampString;
    finishedAt?: TimestampString | null;
  } & BuildJobDispatch_Key;
  recordings: {
    fileName: string;
    expiresAt: TimestampString;
    playbackUrl: string;
  }[];
  latestForHead?: unknown | null;
}

export interface GetPullRequestCommentExecutionVariables {
  jobId: string;
  runId?: string;
}

export interface GetPullRequestFailureLogData {
  run?: {
    failed: {
      stepId: string;
    }[];
    tail: {
      stepId?: string | null;
      stream: string;
      message: string;
    }[];
  };
}

export interface GetPullRequestFailureLogVariables {
  jobId: string;
  runId: string;
}

export interface GetQueuedBuildCheckData {
  job?: {
    id: string;
    teamId?: string | null;
    status: string;
    owner: string;
    repo: string;
    workflowName: string;
    workflowFileName: string;
    runsOn?: string | null;
    flutterVersion?: string | null;
    goldenSourceHash?: string | null;
    goldenPackage?: string | null;
    commitSha?: string | null;
    pullRequestNumber?: Int64String | null;
    branch?: string | null;
    installationId?: string | null;
    repositoryId?: Int64String | null;
    githubBaseUrl?: string | null;
    latestRunId?: string | null;
    workerHost?: string | null;
    runCount?: Int64String | null;
    retryCount: number;
    checkRunId?: string | null;
    checkRunNumber?: Int64String | null;
    checkOwner?: string | null;
    checkLeaseUntil?: TimestampString | null;
  } & BuildJob_Key;
  dispatch?: {
    id: string;
  } & BuildJobDispatch_Key;
}

export interface GetQueuedBuildCheckVariables {
  jobId: string;
}

export interface GetRecoverableBuildExecutionsData {
  dispatches: ({
    id: string;
    jobId: string;
    teamId?: string | null;
    activeJobId?: string | null;
    vmName: string;
    runsOn?: string | null;
    orchardWorker?: string | null;
    cpu: number;
    memoryMiB: number;
    image: string;
    cloudRunJob: string;
    state: string;
    launchOwner?: string | null;
    launchLeaseUntil?: TimestampString | null;
    operationName?: string | null;
    executionName?: string | null;
    executorId?: string | null;
    runId?: string | null;
    checkRunId?: string | null;
    pullRequestBaseSha?: string | null;
    pullRequestBaseBranch?: string | null;
    pullRequestMergeSha?: string | null;
    startedAt?: TimestampString | null;
    heartbeatAt?: TimestampString | null;
    deadlineAt?: TimestampString | null;
    outcome?: string | null;
    failureSummary?: string | null;
    resultAt?: TimestampString | null;
    vmRequestedAt?: TimestampString | null;
    vmDeletedAt?: TimestampString | null;
    cleanupOwner?: string | null;
    cleanupLeaseUntil?: TimestampString | null;
    startDeadline: TimestampString;
    createdAt: TimestampString;
    updatedAt: TimestampString;
    finishedAt?: TimestampString | null;
  } & BuildJobDispatch_Key)[];
}

export interface GetSupersededBuildJobsData {
  jobs: ({
    id: string;
  } & BuildJob_Key)[];
}

export interface GetSupersededBuildJobsVariables {
  taskId: string;
  afterId?: string;
}

export interface GitHubConnectionRequest_Key {
  id: string;
  __typename?: "GitHubConnectionRequest_Key";
}

export interface GitHubConnectionSession_Key {
  id: string;
  __typename?: "GitHubConnectionSession_Key";
}

export interface GitHubConnection_Key {
  id: string;
  __typename?: "GitHubConnection_Key";
}

export interface HeartbeatBuildExecutionData {
  updated: number;
}

export interface HeartbeatBuildExecutionVariables {
  id: string;
  executorId: string;
}

export interface InitializeBuildDispatchSchedulerData {
  buildDispatchScheduler_upsert: BuildDispatchScheduler_Key;
}

export interface MarkBuildVmRequestedData {
  buildJobDispatch_updateMany: number;
}

export interface MarkBuildVmRequestedVariables {
  id: string;
  executorId: string;
}

export interface PrepareBuildGuestData {
  buildJobDispatch_updateMany: number;
  buildStep_insert: BuildStep_Key;
}

export interface PrepareBuildGuestVariables {
  id: string;
  jobId: string;
  executorId: string;
  controlHash: string;
  logHash: string;
  commentHash?: string | null;
  checkout: string;
}

export interface PullRequestPlanning_Key {
  id: string;
  __typename?: "PullRequestPlanning_Key";
}

export interface PullRequestQrCommentLease_Key {
  id: string;
  __typename?: "PullRequestQrCommentLease_Key";
}

export interface RecordBuildDispatchLaunchData {
  buildJobDispatch_updateMany: number;
}

export interface RecordBuildDispatchLaunchVariables {
  id: string;
  owner: string;
  operationName: string;
}

export interface RecordBuildExecutionCheckData {
  buildJobDispatch_updateMany: number;
}

export interface RecordBuildExecutionCheckVariables {
  id: string;
  checkRunId?: string | null;
  previousCheckRunId?: string | null;
}

export interface RecordBuildExecutionResultData {
  updated: number;
}

export interface RecordBuildExecutionResultVariables {
  id: string;
  executorId: string;
  outcome: string;
  failureSummary?: string | null;
}

export interface RecordCompletedPullRequestCheckData {
  buildJobDispatch_updateMany: number;
  buildJob_updateMany: number;
}

export interface RecordCompletedPullRequestCheckVariables {
  id: string;
  jobId: string;
  runId: string;
  checkRunId: string;
}

export interface RecordQueuedBuildCheckData {
  buildJob_updateMany: number;
}

export interface RecordQueuedBuildCheckVariables {
  jobId: string;
  owner: string;
  runNumber: Int64String;
  checkRunId: string;
}

export interface ReleaseBuildDispatchSchedulerData {
  buildDispatchScheduler_updateMany: number;
}

export interface ReleaseBuildDispatchSchedulerVariables {
  owner: string;
}

export interface ReleasePullRequestQrCommentData {
  released: number;
}

export interface ReleasePullRequestQrCommentVariables {
  id: string;
  owner: string;
}

export interface ReleaseQueuedBuildCheckData {
  buildJob_updateMany: number;
}

export interface ReleaseQueuedBuildCheckVariables {
  jobId: string;
  owner: string;
}

export interface RenewPullRequestQrCommentData {
  renewed: number;
}

export interface RenewPullRequestQrCommentVariables {
  id: string;
  owner: string;
}

export interface ReserveBuildDispatchRetryData {
  initialized: BuildDispatchScheduler_Key;
  buildJob_updateMany: number;
  reserved?: BuildDispatchScheduler_Key | null;
  query?: {
    scheduler?: {
      retryTaskId?: string | null;
      retryScheduleTime?: TimestampString | null;
    };
  };
}

export interface ReserveBuildDispatchRetryVariables {
  taskId: string;
  jobId?: string;
}

export interface ReserveBuildJobDispatchData {
  buildDispatchScheduler_updateMany: number;
  buildJob_updateMany: number;
  buildJobDispatch_insert: BuildJobDispatch_Key;
}

export interface ReserveBuildJobDispatchVariables {
  owner: string;
  id: string;
  jobId: string;
  vmName: string;
  runsOn?: string;
  orchardWorker?: string | null;
  sharedMachines?: string[];
  linuxRepositoryIds?: Int64String[];
  cpu: number;
  memoryMiB: number;
  image: string;
  cloudRunJob: string;
}

export interface ResolveGoldenRepositoryData {
  candidate?: unknown | null;
}

export interface ResolveGoldenRepositoryVariables {
  teamId: string;
  uid: string;
  appId: Int64String;
  owner: string;
  repo: string;
}

export interface SaveBuildRunRecordingData {
  buildRunRecording_upsert: BuildRunRecording_Key;
}

export interface SaveBuildRunRecordingVariables {
  dispatchId: string;
  jobId: string;
  runId: string;
  slot: number;
  fileName: string;
  sizeBytes: number;
  createdAt: TimestampString;
  expiresAt: TimestampString;
  playbackUrl: string;
}

export interface SecretReference_Key {
  teamId: string;
  name: string;
  __typename?: "SecretReference_Key";
}

export interface SecretVersionCleanup_Key {
  path: string;
  __typename?: "SecretVersionCleanup_Key";
}

export interface SkippedWorkflowCheck_Key {
  id: string;
  __typename?: "SkippedWorkflowCheck_Key";
}

export interface StartSelfHostedBuildExecutionData {
  buildJobDispatch_updateMany: number;
  buildJob_updateMany: number;
  buildRun_insert: BuildRun_Key;
}

export interface StartSelfHostedBuildExecutionVariables {
  id: string;
  jobId: string;
  teamId: string;
  executorId: string;
}

export interface TeamMember_Key {
  id: Int64String;
  __typename?: "TeamMember_Key";
}

export interface Team_Key {
  id: string;
  __typename?: "Team_Key";
}

export interface WebhookTask_Key {
  id: string;
  __typename?: "WebhookTask_Key";
}

/** Generated Node Admin SDK operation action function for the 'GetQueuedBuildCheck' Query. Allow users to execute without passing in DataConnect. */
export function getQueuedBuildCheck(
  dc: DataConnect,
  vars: GetQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetQueuedBuildCheckData>>;
/** Generated Node Admin SDK operation action function for the 'GetQueuedBuildCheck' Query. Allow users to pass in custom DataConnect instances. */
export function getQueuedBuildCheck(
  vars: GetQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetQueuedBuildCheckData>>;

/** Generated Node Admin SDK operation action function for the 'AcquireQueuedBuildCheck' Mutation. Allow users to execute without passing in DataConnect. */
export function acquireQueuedBuildCheck(
  dc: DataConnect,
  vars: AcquireQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireQueuedBuildCheckData>>;
/** Generated Node Admin SDK operation action function for the 'AcquireQueuedBuildCheck' Mutation. Allow users to pass in custom DataConnect instances. */
export function acquireQueuedBuildCheck(
  vars: AcquireQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireQueuedBuildCheckData>>;

/** Generated Node Admin SDK operation action function for the 'RecordQueuedBuildCheck' Mutation. Allow users to execute without passing in DataConnect. */
export function recordQueuedBuildCheck(
  dc: DataConnect,
  vars: RecordQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordQueuedBuildCheckData>>;
/** Generated Node Admin SDK operation action function for the 'RecordQueuedBuildCheck' Mutation. Allow users to pass in custom DataConnect instances. */
export function recordQueuedBuildCheck(
  vars: RecordQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordQueuedBuildCheckData>>;

/** Generated Node Admin SDK operation action function for the 'ReleaseQueuedBuildCheck' Mutation. Allow users to execute without passing in DataConnect. */
export function releaseQueuedBuildCheck(
  dc: DataConnect,
  vars: ReleaseQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReleaseQueuedBuildCheckData>>;
/** Generated Node Admin SDK operation action function for the 'ReleaseQueuedBuildCheck' Mutation. Allow users to pass in custom DataConnect instances. */
export function releaseQueuedBuildCheck(
  vars: ReleaseQueuedBuildCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReleaseQueuedBuildCheckData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildDispatchState' Query. Allow users to execute without passing in DataConnect. */
export function getBuildDispatchState(
  dc: DataConnect,
  vars: GetBuildDispatchStateVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildDispatchStateData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildDispatchState' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildDispatchState(
  vars: GetBuildDispatchStateVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildDispatchStateData>>;

/** Generated Node Admin SDK operation action function for the 'GetActiveBuildDispatches' Query. Allow users to execute without passing in DataConnect. */
export function getActiveBuildDispatches(
  dc: DataConnect,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetActiveBuildDispatchesData>>;
/** Generated Node Admin SDK operation action function for the 'GetActiveBuildDispatches' Query. Allow users to pass in custom DataConnect instances. */
export function getActiveBuildDispatches(
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetActiveBuildDispatchesData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildDispatchExclusions' Query. Allow users to execute without passing in DataConnect. */
export function getBuildDispatchExclusions(
  dc: DataConnect,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildDispatchExclusionsData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildDispatchExclusions' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildDispatchExclusions(
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildDispatchExclusionsData>>;

/** Generated Node Admin SDK operation action function for the 'GetOldestQueuedBuildJob' Query. Allow users to execute without passing in DataConnect. */
export function getOldestQueuedBuildJob(
  dc: DataConnect,
  vars: GetOldestQueuedBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetOldestQueuedBuildJobData>>;
/** Generated Node Admin SDK operation action function for the 'GetOldestQueuedBuildJob' Query. Allow users to pass in custom DataConnect instances. */
export function getOldestQueuedBuildJob(
  vars: GetOldestQueuedBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetOldestQueuedBuildJobData>>;

/** Generated Node Admin SDK operation action function for the 'InitializeBuildDispatchScheduler' Mutation. Allow users to execute without passing in DataConnect. */
export function initializeBuildDispatchScheduler(
  dc: DataConnect,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<InitializeBuildDispatchSchedulerData>>;
/** Generated Node Admin SDK operation action function for the 'InitializeBuildDispatchScheduler' Mutation. Allow users to pass in custom DataConnect instances. */
export function initializeBuildDispatchScheduler(
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<InitializeBuildDispatchSchedulerData>>;

/** Generated Node Admin SDK operation action function for the 'AcquireBuildDispatchScheduler' Mutation. Allow users to execute without passing in DataConnect. */
export function acquireBuildDispatchScheduler(
  dc: DataConnect,
  vars: AcquireBuildDispatchSchedulerVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireBuildDispatchSchedulerData>>;
/** Generated Node Admin SDK operation action function for the 'AcquireBuildDispatchScheduler' Mutation. Allow users to pass in custom DataConnect instances. */
export function acquireBuildDispatchScheduler(
  vars: AcquireBuildDispatchSchedulerVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireBuildDispatchSchedulerData>>;

/** Generated Node Admin SDK operation action function for the 'ReleaseBuildDispatchScheduler' Mutation. Allow users to execute without passing in DataConnect. */
export function releaseBuildDispatchScheduler(
  dc: DataConnect,
  vars: ReleaseBuildDispatchSchedulerVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReleaseBuildDispatchSchedulerData>>;
/** Generated Node Admin SDK operation action function for the 'ReleaseBuildDispatchScheduler' Mutation. Allow users to pass in custom DataConnect instances. */
export function releaseBuildDispatchScheduler(
  vars: ReleaseBuildDispatchSchedulerVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReleaseBuildDispatchSchedulerData>>;

/** Generated Node Admin SDK operation action function for the 'ReserveBuildJobDispatch' Mutation. Allow users to execute without passing in DataConnect. */
export function reserveBuildJobDispatch(
  dc: DataConnect,
  vars: ReserveBuildJobDispatchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReserveBuildJobDispatchData>>;
/** Generated Node Admin SDK operation action function for the 'ReserveBuildJobDispatch' Mutation. Allow users to pass in custom DataConnect instances. */
export function reserveBuildJobDispatch(
  vars: ReserveBuildJobDispatchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReserveBuildJobDispatchData>>;

/** Generated Node Admin SDK operation action function for the 'ExpireUnstartedBuildDispatches' Mutation. Allow users to execute without passing in DataConnect. */
export function expireUnstartedBuildDispatches(
  dc: DataConnect,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ExpireUnstartedBuildDispatchesData>>;
/** Generated Node Admin SDK operation action function for the 'ExpireUnstartedBuildDispatches' Mutation. Allow users to pass in custom DataConnect instances. */
export function expireUnstartedBuildDispatches(
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ExpireUnstartedBuildDispatchesData>>;

/** Generated Node Admin SDK operation action function for the 'GetSupersededBuildJobs' Query. Allow users to execute without passing in DataConnect. */
export function getSupersededBuildJobs(
  dc: DataConnect,
  vars: GetSupersededBuildJobsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetSupersededBuildJobsData>>;
/** Generated Node Admin SDK operation action function for the 'GetSupersededBuildJobs' Query. Allow users to pass in custom DataConnect instances. */
export function getSupersededBuildJobs(
  vars: GetSupersededBuildJobsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetSupersededBuildJobsData>>;

/** Generated Node Admin SDK operation action function for the 'CancelUnstartedBuildDispatch' Mutation. Allow users to execute without passing in DataConnect. */
export function cancelUnstartedBuildDispatch(
  dc: DataConnect,
  vars: CancelUnstartedBuildDispatchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CancelUnstartedBuildDispatchData>>;
/** Generated Node Admin SDK operation action function for the 'CancelUnstartedBuildDispatch' Mutation. Allow users to pass in custom DataConnect instances. */
export function cancelUnstartedBuildDispatch(
  vars: CancelUnstartedBuildDispatchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CancelUnstartedBuildDispatchData>>;

/** Generated Node Admin SDK operation action function for the 'AcknowledgeBuildJobCancellation' Mutation. Allow users to execute without passing in DataConnect. */
export function acknowledgeBuildJobCancellation(
  dc: DataConnect,
  vars: AcknowledgeBuildJobCancellationVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcknowledgeBuildJobCancellationData>>;
/** Generated Node Admin SDK operation action function for the 'AcknowledgeBuildJobCancellation' Mutation. Allow users to pass in custom DataConnect instances. */
export function acknowledgeBuildJobCancellation(
  vars: AcknowledgeBuildJobCancellationVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcknowledgeBuildJobCancellationData>>;

/** Generated Node Admin SDK operation action function for the 'AcquireBuildDispatchLaunch' Mutation. Allow users to execute without passing in DataConnect. */
export function acquireBuildDispatchLaunch(
  dc: DataConnect,
  vars: AcquireBuildDispatchLaunchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireBuildDispatchLaunchData>>;
/** Generated Node Admin SDK operation action function for the 'AcquireBuildDispatchLaunch' Mutation. Allow users to pass in custom DataConnect instances. */
export function acquireBuildDispatchLaunch(
  vars: AcquireBuildDispatchLaunchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireBuildDispatchLaunchData>>;

/** Generated Node Admin SDK operation action function for the 'RecordBuildDispatchLaunch' Mutation. Allow users to execute without passing in DataConnect. */
export function recordBuildDispatchLaunch(
  dc: DataConnect,
  vars: RecordBuildDispatchLaunchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordBuildDispatchLaunchData>>;
/** Generated Node Admin SDK operation action function for the 'RecordBuildDispatchLaunch' Mutation. Allow users to pass in custom DataConnect instances. */
export function recordBuildDispatchLaunch(
  vars: RecordBuildDispatchLaunchVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordBuildDispatchLaunchData>>;

/** Generated Node Admin SDK operation action function for the 'ClaimBuildJobExecution' Mutation. Allow users to execute without passing in DataConnect. */
export function claimBuildJobExecution(
  dc: DataConnect,
  vars: ClaimBuildJobExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ClaimBuildJobExecutionData>>;
/** Generated Node Admin SDK operation action function for the 'ClaimBuildJobExecution' Mutation. Allow users to pass in custom DataConnect instances. */
export function claimBuildJobExecution(
  vars: ClaimBuildJobExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ClaimBuildJobExecutionData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildExecution' Query. Allow users to execute without passing in DataConnect. */
export function getBuildExecution(
  dc: DataConnect,
  vars: GetBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildExecutionData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildExecution' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildExecution(
  vars: GetBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildExecutionData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildExecutorContext' Query. Allow users to execute without passing in DataConnect. */
export function getBuildExecutorContext(
  dc: DataConnect,
  vars: GetBuildExecutorContextVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildExecutorContextData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildExecutorContext' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildExecutorContext(
  vars: GetBuildExecutorContextVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildExecutorContextData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildExecutionSecrets' Query. Allow users to execute without passing in DataConnect. */
export function getBuildExecutionSecrets(
  dc: DataConnect,
  vars: GetBuildExecutionSecretsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildExecutionSecretsData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildExecutionSecrets' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildExecutionSecrets(
  vars: GetBuildExecutionSecretsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildExecutionSecretsData>>;

/** Generated Node Admin SDK operation action function for the 'StartSelfHostedBuildExecution' Mutation. Allow users to execute without passing in DataConnect. */
export function startSelfHostedBuildExecution(
  dc: DataConnect,
  vars: StartSelfHostedBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<StartSelfHostedBuildExecutionData>>;
/** Generated Node Admin SDK operation action function for the 'StartSelfHostedBuildExecution' Mutation. Allow users to pass in custom DataConnect instances. */
export function startSelfHostedBuildExecution(
  vars: StartSelfHostedBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<StartSelfHostedBuildExecutionData>>;

/** Generated Node Admin SDK operation action function for the 'ConfigureBuildExecutionRun' Mutation. Allow users to execute without passing in DataConnect. */
export function configureBuildExecutionRun(
  dc: DataConnect,
  vars: ConfigureBuildExecutionRunVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ConfigureBuildExecutionRunData>>;
/** Generated Node Admin SDK operation action function for the 'ConfigureBuildExecutionRun' Mutation. Allow users to pass in custom DataConnect instances. */
export function configureBuildExecutionRun(
  vars: ConfigureBuildExecutionRunVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ConfigureBuildExecutionRunData>>;

/** Generated Node Admin SDK operation action function for the 'HeartbeatBuildExecution' Mutation. Allow users to execute without passing in DataConnect. */
export function heartbeatBuildExecution(
  dc: DataConnect,
  vars: HeartbeatBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<HeartbeatBuildExecutionData>>;
/** Generated Node Admin SDK operation action function for the 'HeartbeatBuildExecution' Mutation. Allow users to pass in custom DataConnect instances. */
export function heartbeatBuildExecution(
  vars: HeartbeatBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<HeartbeatBuildExecutionData>>;

/** Generated Node Admin SDK operation action function for the 'MarkBuildVmRequested' Mutation. Allow users to execute without passing in DataConnect. */
export function markBuildVmRequested(
  dc: DataConnect,
  vars: MarkBuildVmRequestedVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<MarkBuildVmRequestedData>>;
/** Generated Node Admin SDK operation action function for the 'MarkBuildVmRequested' Mutation. Allow users to pass in custom DataConnect instances. */
export function markBuildVmRequested(
  vars: MarkBuildVmRequestedVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<MarkBuildVmRequestedData>>;

/** Generated Node Admin SDK operation action function for the 'RecordBuildExecutionCheck' Mutation. Allow users to execute without passing in DataConnect. */
export function recordBuildExecutionCheck(
  dc: DataConnect,
  vars: RecordBuildExecutionCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordBuildExecutionCheckData>>;
/** Generated Node Admin SDK operation action function for the 'RecordBuildExecutionCheck' Mutation. Allow users to pass in custom DataConnect instances. */
export function recordBuildExecutionCheck(
  vars: RecordBuildExecutionCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordBuildExecutionCheckData>>;

/** Generated Node Admin SDK operation action function for the 'RecordBuildExecutionResult' Mutation. Allow users to execute without passing in DataConnect. */
export function recordBuildExecutionResult(
  dc: DataConnect,
  vars: RecordBuildExecutionResultVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordBuildExecutionResultData>>;
/** Generated Node Admin SDK operation action function for the 'RecordBuildExecutionResult' Mutation. Allow users to pass in custom DataConnect instances. */
export function recordBuildExecutionResult(
  vars: RecordBuildExecutionResultVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordBuildExecutionResultData>>;

/** Generated Node Admin SDK operation action function for the 'GetRecoverableBuildExecutions' Query. Allow users to execute without passing in DataConnect. */
export function getRecoverableBuildExecutions(
  dc: DataConnect,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetRecoverableBuildExecutionsData>>;
/** Generated Node Admin SDK operation action function for the 'GetRecoverableBuildExecutions' Query. Allow users to pass in custom DataConnect instances. */
export function getRecoverableBuildExecutions(
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetRecoverableBuildExecutionsData>>;

/** Generated Node Admin SDK operation action function for the 'GetFinishedBuildExecutionsForVms' Query. Allow users to execute without passing in DataConnect. */
export function getFinishedBuildExecutionsForVms(
  dc: DataConnect,
  vars: GetFinishedBuildExecutionsForVmsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetFinishedBuildExecutionsForVmsData>>;
/** Generated Node Admin SDK operation action function for the 'GetFinishedBuildExecutionsForVms' Query. Allow users to pass in custom DataConnect instances. */
export function getFinishedBuildExecutionsForVms(
  vars: GetFinishedBuildExecutionsForVmsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetFinishedBuildExecutionsForVmsData>>;

/** Generated Node Admin SDK operation action function for the 'AcquireBuildExecutionCleanup' Mutation. Allow users to execute without passing in DataConnect. */
export function acquireBuildExecutionCleanup(
  dc: DataConnect,
  vars: AcquireBuildExecutionCleanupVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireBuildExecutionCleanupData>>;
/** Generated Node Admin SDK operation action function for the 'AcquireBuildExecutionCleanup' Mutation. Allow users to pass in custom DataConnect instances. */
export function acquireBuildExecutionCleanup(
  vars: AcquireBuildExecutionCleanupVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<AcquireBuildExecutionCleanupData>>;

/** Generated Node Admin SDK operation action function for the 'ConfirmBuildVmDeleted' Mutation. Allow users to execute without passing in DataConnect. */
export function confirmBuildVmDeleted(
  dc: DataConnect,
  vars: ConfirmBuildVmDeletedVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ConfirmBuildVmDeletedData>>;
/** Generated Node Admin SDK operation action function for the 'ConfirmBuildVmDeleted' Mutation. Allow users to pass in custom DataConnect instances. */
export function confirmBuildVmDeleted(
  vars: ConfirmBuildVmDeletedVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ConfirmBuildVmDeletedData>>;

/** Generated Node Admin SDK operation action function for the 'CompleteBuildExecution' Mutation. Allow users to execute without passing in DataConnect. */
export function completeBuildExecution(
  dc: DataConnect,
  vars: CompleteBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CompleteBuildExecutionData>>;
/** Generated Node Admin SDK operation action function for the 'CompleteBuildExecution' Mutation. Allow users to pass in custom DataConnect instances. */
export function completeBuildExecution(
  vars: CompleteBuildExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CompleteBuildExecutionData>>;

/** Generated Node Admin SDK operation action function for the 'ResolveGoldenRepository' Query. Allow users to execute without passing in DataConnect. */
export function resolveGoldenRepository(
  dc: DataConnect,
  vars: ResolveGoldenRepositoryVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ResolveGoldenRepositoryData>>;
/** Generated Node Admin SDK operation action function for the 'ResolveGoldenRepository' Query. Allow users to pass in custom DataConnect instances. */
export function resolveGoldenRepository(
  vars: ResolveGoldenRepositoryVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ResolveGoldenRepositoryData>>;

/** Generated Node Admin SDK operation action function for the 'GetGoldenAccess' Query. Allow users to execute without passing in DataConnect. */
export function getGoldenAccess(
  dc: DataConnect,
  vars: GetGoldenAccessVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetGoldenAccessData>>;
/** Generated Node Admin SDK operation action function for the 'GetGoldenAccess' Query. Allow users to pass in custom DataConnect instances. */
export function getGoldenAccess(
  vars: GetGoldenAccessVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetGoldenAccessData>>;

/** Generated Node Admin SDK operation action function for the 'GetGoldenJob' Query. Allow users to execute without passing in DataConnect. */
export function getGoldenJob(
  dc: DataConnect,
  vars: GetGoldenJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetGoldenJobData>>;
/** Generated Node Admin SDK operation action function for the 'GetGoldenJob' Query. Allow users to pass in custom DataConnect instances. */
export function getGoldenJob(
  vars: GetGoldenJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetGoldenJobData>>;

/** Generated Node Admin SDK operation action function for the 'CreateGoldenJob' Mutation. Allow users to execute without passing in DataConnect. */
export function createGoldenJob(
  dc: DataConnect,
  vars: CreateGoldenJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CreateGoldenJobData>>;
/** Generated Node Admin SDK operation action function for the 'CreateGoldenJob' Mutation. Allow users to pass in custom DataConnect instances. */
export function createGoldenJob(
  vars: CreateGoldenJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CreateGoldenJobData>>;

/** Generated Node Admin SDK operation action function for the 'PrepareBuildGuest' Mutation. Allow users to execute without passing in DataConnect. */
export function prepareBuildGuest(
  dc: DataConnect,
  vars: PrepareBuildGuestVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<PrepareBuildGuestData>>;
/** Generated Node Admin SDK operation action function for the 'PrepareBuildGuest' Mutation. Allow users to pass in custom DataConnect instances. */
export function prepareBuildGuest(
  vars: PrepareBuildGuestVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<PrepareBuildGuestData>>;

/** Generated Node Admin SDK operation action function for the 'BeginGuestWorkflow' Mutation. Allow users to execute without passing in DataConnect. */
export function beginGuestWorkflow(
  dc: DataConnect,
  vars: BeginGuestWorkflowVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<BeginGuestWorkflowData>>;
/** Generated Node Admin SDK operation action function for the 'BeginGuestWorkflow' Mutation. Allow users to pass in custom DataConnect instances. */
export function beginGuestWorkflow(
  vars: BeginGuestWorkflowVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<BeginGuestWorkflowData>>;

/** Generated Node Admin SDK operation action function for the 'FinishGuestBuild' Mutation. Allow users to execute without passing in DataConnect. */
export function finishGuestBuild(
  dc: DataConnect,
  vars: FinishGuestBuildVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<FinishGuestBuildData>>;
/** Generated Node Admin SDK operation action function for the 'FinishGuestBuild' Mutation. Allow users to pass in custom DataConnect instances. */
export function finishGuestBuild(
  vars: FinishGuestBuildVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<FinishGuestBuildData>>;

/** Generated Node Admin SDK operation action function for the 'GetPullRequestCommentExecution' Query. Allow users to execute without passing in DataConnect. */
export function getPullRequestCommentExecution(
  dc: DataConnect,
  vars: GetPullRequestCommentExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetPullRequestCommentExecutionData>>;
/** Generated Node Admin SDK operation action function for the 'GetPullRequestCommentExecution' Query. Allow users to pass in custom DataConnect instances. */
export function getPullRequestCommentExecution(
  vars: GetPullRequestCommentExecutionVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetPullRequestCommentExecutionData>>;

/** Generated Node Admin SDK operation action function for the 'RecordCompletedPullRequestCheck' Mutation. Allow users to execute without passing in DataConnect. */
export function recordCompletedPullRequestCheck(
  dc: DataConnect,
  vars: RecordCompletedPullRequestCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordCompletedPullRequestCheckData>>;
/** Generated Node Admin SDK operation action function for the 'RecordCompletedPullRequestCheck' Mutation. Allow users to pass in custom DataConnect instances. */
export function recordCompletedPullRequestCheck(
  vars: RecordCompletedPullRequestCheckVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RecordCompletedPullRequestCheckData>>;

/** Generated Node Admin SDK operation action function for the 'GetPullRequestFailureLog' Query. Allow users to execute without passing in DataConnect. */
export function getPullRequestFailureLog(
  dc: DataConnect,
  vars: GetPullRequestFailureLogVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetPullRequestFailureLogData>>;
/** Generated Node Admin SDK operation action function for the 'GetPullRequestFailureLog' Query. Allow users to pass in custom DataConnect instances. */
export function getPullRequestFailureLog(
  vars: GetPullRequestFailureLogVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetPullRequestFailureLogData>>;

/** Generated Node Admin SDK operation action function for the 'ClaimPullRequestQrComment' Mutation. Allow users to execute without passing in DataConnect. */
export function claimPullRequestQrComment(
  dc: DataConnect,
  vars: ClaimPullRequestQrCommentVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ClaimPullRequestQrCommentData>>;
/** Generated Node Admin SDK operation action function for the 'ClaimPullRequestQrComment' Mutation. Allow users to pass in custom DataConnect instances. */
export function claimPullRequestQrComment(
  vars: ClaimPullRequestQrCommentVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ClaimPullRequestQrCommentData>>;

/** Generated Node Admin SDK operation action function for the 'RenewPullRequestQrComment' Mutation. Allow users to execute without passing in DataConnect. */
export function renewPullRequestQrComment(
  dc: DataConnect,
  vars: RenewPullRequestQrCommentVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RenewPullRequestQrCommentData>>;
/** Generated Node Admin SDK operation action function for the 'RenewPullRequestQrComment' Mutation. Allow users to pass in custom DataConnect instances. */
export function renewPullRequestQrComment(
  vars: RenewPullRequestQrCommentVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RenewPullRequestQrCommentData>>;

/** Generated Node Admin SDK operation action function for the 'ReleasePullRequestQrComment' Mutation. Allow users to execute without passing in DataConnect. */
export function releasePullRequestQrComment(
  dc: DataConnect,
  vars: ReleasePullRequestQrCommentVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReleasePullRequestQrCommentData>>;
/** Generated Node Admin SDK operation action function for the 'ReleasePullRequestQrComment' Mutation. Allow users to pass in custom DataConnect instances. */
export function releasePullRequestQrComment(
  vars: ReleasePullRequestQrCommentVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReleasePullRequestQrCommentData>>;

/** Generated Node Admin SDK operation action function for the 'SaveBuildRunRecording' Mutation. Allow users to execute without passing in DataConnect. */
export function saveBuildRunRecording(
  dc: DataConnect,
  vars: SaveBuildRunRecordingVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<SaveBuildRunRecordingData>>;
/** Generated Node Admin SDK operation action function for the 'SaveBuildRunRecording' Mutation. Allow users to pass in custom DataConnect instances. */
export function saveBuildRunRecording(
  vars: SaveBuildRunRecordingVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<SaveBuildRunRecordingData>>;

/** Generated Node Admin SDK operation action function for the 'ReserveBuildDispatchRetry' Mutation. Allow users to execute without passing in DataConnect. */
export function reserveBuildDispatchRetry(
  dc: DataConnect,
  vars: ReserveBuildDispatchRetryVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReserveBuildDispatchRetryData>>;
/** Generated Node Admin SDK operation action function for the 'ReserveBuildDispatchRetry' Mutation. Allow users to pass in custom DataConnect instances. */
export function reserveBuildDispatchRetry(
  vars: ReserveBuildDispatchRetryVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ReserveBuildDispatchRetryData>>;

/** Generated Node Admin SDK operation action function for the 'ConsumeBuildDispatchRetry' Mutation. Allow users to execute without passing in DataConnect. */
export function consumeBuildDispatchRetry(
  dc: DataConnect,
  vars: ConsumeBuildDispatchRetryVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ConsumeBuildDispatchRetryData>>;
/** Generated Node Admin SDK operation action function for the 'ConsumeBuildDispatchRetry' Mutation. Allow users to pass in custom DataConnect instances. */
export function consumeBuildDispatchRetry(
  vars: ConsumeBuildDispatchRetryVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<ConsumeBuildDispatchRetryData>>;

/** Generated Node Admin SDK operation action function for the 'GetPendingBuildDispatchWork' Query. Allow users to execute without passing in DataConnect. */
export function getPendingBuildDispatchWork(
  dc: DataConnect,
  vars?: GetPendingBuildDispatchWorkVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetPendingBuildDispatchWorkData>>;
/** Generated Node Admin SDK operation action function for the 'GetPendingBuildDispatchWork' Query. Allow users to pass in custom DataConnect instances. */
export function getPendingBuildDispatchWork(
  vars?: GetPendingBuildDispatchWorkVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetPendingBuildDispatchWorkData>>;

/** Generated Node Admin SDK operation action function for the 'CompleteBuildDispatchRetryJob' Mutation. Allow users to execute without passing in DataConnect. */
export function completeBuildDispatchRetryJob(
  dc: DataConnect,
  vars: CompleteBuildDispatchRetryJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CompleteBuildDispatchRetryJobData>>;
/** Generated Node Admin SDK operation action function for the 'CompleteBuildDispatchRetryJob' Mutation. Allow users to pass in custom DataConnect instances. */
export function completeBuildDispatchRetryJob(
  vars: CompleteBuildDispatchRetryJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CompleteBuildDispatchRetryJobData>>;
