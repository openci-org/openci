const { validateAdminArgs } = require("firebase-admin/data-connect");

const connectorConfig = {
  connector: "dispatch",
  serviceId: "openci-b1b91-service",
  location: "asia-northeast1",
};
exports.connectorConfig = connectorConfig;

function getQueuedBuildCheck(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetQueuedBuildCheck", inputVars, inputOpts);
}
exports.getQueuedBuildCheck = getQueuedBuildCheck;

function acquireQueuedBuildCheck(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("AcquireQueuedBuildCheck", inputVars, inputOpts);
}
exports.acquireQueuedBuildCheck = acquireQueuedBuildCheck;

function recordQueuedBuildCheck(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("RecordQueuedBuildCheck", inputVars, inputOpts);
}
exports.recordQueuedBuildCheck = recordQueuedBuildCheck;

function releaseQueuedBuildCheck(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ReleaseQueuedBuildCheck", inputVars, inputOpts);
}
exports.releaseQueuedBuildCheck = releaseQueuedBuildCheck;

function getBuildDispatchState(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetBuildDispatchState", inputVars, inputOpts);
}
exports.getBuildDispatchState = getBuildDispatchState;

function getActiveBuildDispatches(dcOrOptions, options) {
  const { dc: dcInstance, options: inputOpts } = validateAdminArgs(
    connectorConfig,
    dcOrOptions,
    options,
    undefined,
  );
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetActiveBuildDispatches", undefined, inputOpts);
}
exports.getActiveBuildDispatches = getActiveBuildDispatches;

function getBuildDispatchExclusions(dcOrOptions, options) {
  const { dc: dcInstance, options: inputOpts } = validateAdminArgs(
    connectorConfig,
    dcOrOptions,
    options,
    undefined,
  );
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetBuildDispatchExclusions", undefined, inputOpts);
}
exports.getBuildDispatchExclusions = getBuildDispatchExclusions;

function getOldestQueuedBuildJob(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetOldestQueuedBuildJob", inputVars, inputOpts);
}
exports.getOldestQueuedBuildJob = getOldestQueuedBuildJob;

function initializeBuildDispatchScheduler(dcOrOptions, options) {
  const { dc: dcInstance, options: inputOpts } = validateAdminArgs(
    connectorConfig,
    dcOrOptions,
    options,
    undefined,
  );
  dcInstance.useGen(true);
  return dcInstance.executeMutation("InitializeBuildDispatchScheduler", undefined, inputOpts);
}
exports.initializeBuildDispatchScheduler = initializeBuildDispatchScheduler;

function acquireBuildDispatchScheduler(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("AcquireBuildDispatchScheduler", inputVars, inputOpts);
}
exports.acquireBuildDispatchScheduler = acquireBuildDispatchScheduler;

function releaseBuildDispatchScheduler(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ReleaseBuildDispatchScheduler", inputVars, inputOpts);
}
exports.releaseBuildDispatchScheduler = releaseBuildDispatchScheduler;

function reserveBuildJobDispatch(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ReserveBuildJobDispatch", inputVars, inputOpts);
}
exports.reserveBuildJobDispatch = reserveBuildJobDispatch;

function expireUnstartedBuildDispatches(dcOrOptions, options) {
  const { dc: dcInstance, options: inputOpts } = validateAdminArgs(
    connectorConfig,
    dcOrOptions,
    options,
    undefined,
  );
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ExpireUnstartedBuildDispatches", undefined, inputOpts);
}
exports.expireUnstartedBuildDispatches = expireUnstartedBuildDispatches;

function getSupersededBuildJobs(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetSupersededBuildJobs", inputVars, inputOpts);
}
exports.getSupersededBuildJobs = getSupersededBuildJobs;

function cancelUnstartedBuildDispatch(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("CancelUnstartedBuildDispatch", inputVars, inputOpts);
}
exports.cancelUnstartedBuildDispatch = cancelUnstartedBuildDispatch;

function acknowledgeBuildJobCancellation(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("AcknowledgeBuildJobCancellation", inputVars, inputOpts);
}
exports.acknowledgeBuildJobCancellation = acknowledgeBuildJobCancellation;

function acquireBuildDispatchLaunch(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("AcquireBuildDispatchLaunch", inputVars, inputOpts);
}
exports.acquireBuildDispatchLaunch = acquireBuildDispatchLaunch;

function recordBuildDispatchLaunch(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("RecordBuildDispatchLaunch", inputVars, inputOpts);
}
exports.recordBuildDispatchLaunch = recordBuildDispatchLaunch;

function claimBuildJobExecution(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ClaimBuildJobExecution", inputVars, inputOpts);
}
exports.claimBuildJobExecution = claimBuildJobExecution;

function getBuildExecution(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetBuildExecution", inputVars, inputOpts);
}
exports.getBuildExecution = getBuildExecution;

function getBuildExecutorContext(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetBuildExecutorContext", inputVars, inputOpts);
}
exports.getBuildExecutorContext = getBuildExecutorContext;

function getBuildExecutionSecrets(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetBuildExecutionSecrets", inputVars, inputOpts);
}
exports.getBuildExecutionSecrets = getBuildExecutionSecrets;

function startSelfHostedBuildExecution(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("StartSelfHostedBuildExecution", inputVars, inputOpts);
}
exports.startSelfHostedBuildExecution = startSelfHostedBuildExecution;

function configureBuildExecutionRun(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ConfigureBuildExecutionRun", inputVars, inputOpts);
}
exports.configureBuildExecutionRun = configureBuildExecutionRun;

function heartbeatBuildExecution(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("HeartbeatBuildExecution", inputVars, inputOpts);
}
exports.heartbeatBuildExecution = heartbeatBuildExecution;

function markBuildVmRequested(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("MarkBuildVmRequested", inputVars, inputOpts);
}
exports.markBuildVmRequested = markBuildVmRequested;

function recordBuildExecutionCheck(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("RecordBuildExecutionCheck", inputVars, inputOpts);
}
exports.recordBuildExecutionCheck = recordBuildExecutionCheck;

function recordBuildExecutionResult(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("RecordBuildExecutionResult", inputVars, inputOpts);
}
exports.recordBuildExecutionResult = recordBuildExecutionResult;

function getRecoverableBuildExecutions(dcOrOptions, options) {
  const { dc: dcInstance, options: inputOpts } = validateAdminArgs(
    connectorConfig,
    dcOrOptions,
    options,
    undefined,
  );
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetRecoverableBuildExecutions", undefined, inputOpts);
}
exports.getRecoverableBuildExecutions = getRecoverableBuildExecutions;

function getFinishedBuildExecutionsForVms(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetFinishedBuildExecutionsForVms", inputVars, inputOpts);
}
exports.getFinishedBuildExecutionsForVms = getFinishedBuildExecutionsForVms;

function acquireBuildExecutionCleanup(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("AcquireBuildExecutionCleanup", inputVars, inputOpts);
}
exports.acquireBuildExecutionCleanup = acquireBuildExecutionCleanup;

function confirmBuildVmDeleted(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ConfirmBuildVmDeleted", inputVars, inputOpts);
}
exports.confirmBuildVmDeleted = confirmBuildVmDeleted;

function completeBuildExecution(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("CompleteBuildExecution", inputVars, inputOpts);
}
exports.completeBuildExecution = completeBuildExecution;

function resolveGoldenRepository(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("ResolveGoldenRepository", inputVars, inputOpts);
}
exports.resolveGoldenRepository = resolveGoldenRepository;

function getGoldenAccess(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetGoldenAccess", inputVars, inputOpts);
}
exports.getGoldenAccess = getGoldenAccess;

function getGoldenJob(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetGoldenJob", inputVars, inputOpts);
}
exports.getGoldenJob = getGoldenJob;

function createGoldenJob(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("CreateGoldenJob", inputVars, inputOpts);
}
exports.createGoldenJob = createGoldenJob;

function prepareBuildGuest(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("PrepareBuildGuest", inputVars, inputOpts);
}
exports.prepareBuildGuest = prepareBuildGuest;

function beginGuestWorkflow(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("BeginGuestWorkflow", inputVars, inputOpts);
}
exports.beginGuestWorkflow = beginGuestWorkflow;

function finishGuestBuild(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("FinishGuestBuild", inputVars, inputOpts);
}
exports.finishGuestBuild = finishGuestBuild;

function getPullRequestCommentExecution(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetPullRequestCommentExecution", inputVars, inputOpts);
}
exports.getPullRequestCommentExecution = getPullRequestCommentExecution;

function recordCompletedPullRequestCheck(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("RecordCompletedPullRequestCheck", inputVars, inputOpts);
}
exports.recordCompletedPullRequestCheck = recordCompletedPullRequestCheck;

function getPullRequestFailureLog(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetPullRequestFailureLog", inputVars, inputOpts);
}
exports.getPullRequestFailureLog = getPullRequestFailureLog;

function claimPullRequestQrComment(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ClaimPullRequestQrComment", inputVars, inputOpts);
}
exports.claimPullRequestQrComment = claimPullRequestQrComment;

function renewPullRequestQrComment(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("RenewPullRequestQrComment", inputVars, inputOpts);
}
exports.renewPullRequestQrComment = renewPullRequestQrComment;

function releasePullRequestQrComment(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ReleasePullRequestQrComment", inputVars, inputOpts);
}
exports.releasePullRequestQrComment = releasePullRequestQrComment;

function saveBuildRunRecording(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("SaveBuildRunRecording", inputVars, inputOpts);
}
exports.saveBuildRunRecording = saveBuildRunRecording;

function reserveBuildDispatchRetry(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ReserveBuildDispatchRetry", inputVars, inputOpts);
}
exports.reserveBuildDispatchRetry = reserveBuildDispatchRetry;

function consumeBuildDispatchRetry(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("ConsumeBuildDispatchRetry", inputVars, inputOpts);
}
exports.consumeBuildDispatchRetry = consumeBuildDispatchRetry;

function getPendingBuildDispatchWork(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, false);
  dcInstance.useGen(true);
  return dcInstance.executeQuery("GetPendingBuildDispatchWork", inputVars, inputOpts);
}
exports.getPendingBuildDispatchWork = getPendingBuildDispatchWork;

function completeBuildDispatchRetryJob(dcOrVarsOrOptions, varsOrOptions, options) {
  const {
    dc: dcInstance,
    vars: inputVars,
    options: inputOpts,
  } = validateAdminArgs(connectorConfig, dcOrVarsOrOptions, varsOrOptions, options, true, true);
  dcInstance.useGen(true);
  return dcInstance.executeMutation("CompleteBuildDispatchRetryJob", inputVars, inputOpts);
}
exports.completeBuildDispatchRetryJob = completeBuildDispatchRetryJob;
