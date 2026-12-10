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

export interface CancelBuildJobData {
  cancelled: number;
  result?: {
    job?: {
      id: string;
      status: string;
      retryCount: number;
      cancellationSyncPending: boolean;
    } & BuildJob_Key;
  };
}

export interface CancelBuildJobVariables {
  teamId: string;
  id: string;
  expectedRetryCount: number;
}

export interface FindBuildJobsData {
  jobs?: unknown[] | null;
}

export interface FindBuildJobsVariables {
  teamId: string;
  githubBaseUrl: string;
  owner: string;
  repo: string;
  pullRequestNumber?: Int64String;
  commitSha?: string;
  limit?: number;
  offset?: number;
}

export interface GetBuildJobData {
  job?: {
    teamId?: string | null;
    id: string;
    status: string;
    owner: string;
    repo: string;
    workflowName: string;
    workflowFileName: string;
    commitSha?: string | null;
    commitMessage?: string | null;
    pullRequestNumber?: Int64String | null;
    branch?: string | null;
    tagName?: string | null;
    jobKey?: string | null;
    workflowJobKey?: string | null;
    matrix?: string | null;
    matrixLabel?: string | null;
    needs?: string | null;
    runsOn?: string | null;
    runCount?: Int64String | null;
    retryCount: number;
    latestRunId?: string | null;
    createdAt: Int64String;
    updatedAt: Int64String;
    completedAt?: Int64String | null;
    githubBaseUrl?: string | null;
    failureSummary?: string | null;
  } & BuildJob_Key;
}

export interface GetBuildJobRecordingsData {
  recordings: {
    fileName: string;
    expiresAt: TimestampString;
    playbackUrl: string;
    run: {
      runNumber?: Int64String | null;
    };
  }[];
}

export interface GetBuildJobRecordingsVariables {
  teamId: string;
  jobId: string;
}

export interface GetBuildJobVariables {
  id: string;
}

export interface GetBuildJobsData {
  buildJobs: ({
    teamId?: string | null;
    id: string;
    status: string;
    owner: string;
    repo: string;
    workflowName: string;
    workflowFileName: string;
    commitSha?: string | null;
    commitMessage?: string | null;
    pullRequestNumber?: Int64String | null;
    branch?: string | null;
    tagName?: string | null;
    jobKey?: string | null;
    workflowJobKey?: string | null;
    matrix?: string | null;
    matrixLabel?: string | null;
    needs?: string | null;
    runsOn?: string | null;
    runCount?: Int64String | null;
    retryCount: number;
    latestRunId?: string | null;
    createdAt: Int64String;
    updatedAt: Int64String;
    completedAt?: Int64String | null;
    githubBaseUrl?: string | null;
    failureSummary?: string | null;
  } & BuildJob_Key)[];
}

export interface GetBuildJobsVariables {
  teamId: string;
  offset?: number;
  limit?: number;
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

export interface PullRequestPlanning_Key {
  id: string;
  __typename?: "PullRequestPlanning_Key";
}

export interface PullRequestQrCommentLease_Key {
  id: string;
  __typename?: "PullRequestQrCommentLease_Key";
}

export interface RetryBuildJobData {
  retried: number;
  result?: {
    job?: {
      id: string;
      status: string;
      retryCount: number;
      runCount?: Int64String | null;
      latestRunId?: string | null;
    } & BuildJob_Key;
  };
}

export interface RetryBuildJobVariables {
  id: string;
  expectedRetryCount: number;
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

/** Generated Node Admin SDK operation action function for the 'RetryBuildJob' Mutation. Allow users to execute without passing in DataConnect. */
export function retryBuildJob(
  dc: DataConnect,
  vars: RetryBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RetryBuildJobData>>;
/** Generated Node Admin SDK operation action function for the 'RetryBuildJob' Mutation. Allow users to pass in custom DataConnect instances. */
export function retryBuildJob(
  vars: RetryBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<RetryBuildJobData>>;

/** Generated Node Admin SDK operation action function for the 'CancelBuildJob' Mutation. Allow users to execute without passing in DataConnect. */
export function cancelBuildJob(
  dc: DataConnect,
  vars: CancelBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CancelBuildJobData>>;
/** Generated Node Admin SDK operation action function for the 'CancelBuildJob' Mutation. Allow users to pass in custom DataConnect instances. */
export function cancelBuildJob(
  vars: CancelBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<CancelBuildJobData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildJobs' Query. Allow users to execute without passing in DataConnect. */
export function getBuildJobs(
  dc: DataConnect,
  vars: GetBuildJobsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildJobsData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildJobs' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildJobs(
  vars: GetBuildJobsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildJobsData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildJob' Query. Allow users to execute without passing in DataConnect. */
export function getBuildJob(
  dc: DataConnect,
  vars: GetBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildJobData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildJob' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildJob(
  vars: GetBuildJobVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildJobData>>;

/** Generated Node Admin SDK operation action function for the 'FindBuildJobs' Query. Allow users to execute without passing in DataConnect. */
export function findBuildJobs(
  dc: DataConnect,
  vars: FindBuildJobsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<FindBuildJobsData>>;
/** Generated Node Admin SDK operation action function for the 'FindBuildJobs' Query. Allow users to pass in custom DataConnect instances. */
export function findBuildJobs(
  vars: FindBuildJobsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<FindBuildJobsData>>;

/** Generated Node Admin SDK operation action function for the 'GetBuildJobRecordings' Query. Allow users to execute without passing in DataConnect. */
export function getBuildJobRecordings(
  dc: DataConnect,
  vars: GetBuildJobRecordingsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildJobRecordingsData>>;
/** Generated Node Admin SDK operation action function for the 'GetBuildJobRecordings' Query. Allow users to pass in custom DataConnect instances. */
export function getBuildJobRecordings(
  vars: GetBuildJobRecordingsVariables,
  options?: OperationOptions,
): Promise<ExecuteOperationResponse<GetBuildJobRecordingsData>>;
