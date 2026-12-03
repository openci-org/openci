part of 'builds.dart';

class CancelBuildJobVariablesBuilder {
  String teamId;
  String id;
  int expectedRetryCount;

  final FirebaseDataConnect _dataConnect;
  CancelBuildJobVariablesBuilder(
    this._dataConnect, {
    required this.teamId,
    required this.id,
    required this.expectedRetryCount,
  });
  Deserializer<CancelBuildJobData> dataDeserializer = (dynamic json) =>
      CancelBuildJobData.fromJson(jsonDecode(json));
  Serializer<CancelBuildJobVariables> varsSerializer =
      (CancelBuildJobVariables vars) => jsonEncode(vars.toJson());
  Future<OperationResult<CancelBuildJobData, CancelBuildJobVariables>>
  execute() {
    return ref().execute();
  }

  MutationRef<CancelBuildJobData, CancelBuildJobVariables> ref() {
    CancelBuildJobVariables vars = CancelBuildJobVariables(
      teamId: teamId,
      id: id,
      expectedRetryCount: expectedRetryCount,
    );
    return _dataConnect.mutation(
      "CancelBuildJob",
      dataDeserializer,
      varsSerializer,
      vars,
    );
  }
}

@immutable
class CancelBuildJobResult {
  final CancelBuildJobResultJob? job;
  CancelBuildJobResult.fromJson(dynamic json)
    : job = json['job'] == null
          ? null
          : CancelBuildJobResultJob.fromJson(json['job']);
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final CancelBuildJobResult otherTyped = other as CancelBuildJobResult;
    return job == otherTyped.job;
  }

  @override
  int get hashCode => job.hashCode;

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    if (job != null) {
      json['job'] = job!.toJson();
    }
    return json;
  }

  CancelBuildJobResult({
    this.job,
  });
}

@immutable
class CancelBuildJobResultJob {
  final String id;
  final String status;
  final int retryCount;
  final bool cancellationSyncPending;
  CancelBuildJobResultJob.fromJson(dynamic json)
    : id = nativeFromJson<String>(json['id']),
      status = nativeFromJson<String>(json['status']),
      retryCount = nativeFromJson<int>(json['retryCount']),
      cancellationSyncPending = nativeFromJson<bool>(
        json['cancellationSyncPending'],
      );
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final CancelBuildJobResultJob otherTyped = other as CancelBuildJobResultJob;
    return id == otherTyped.id &&
        status == otherTyped.status &&
        retryCount == otherTyped.retryCount &&
        cancellationSyncPending == otherTyped.cancellationSyncPending;
  }

  @override
  int get hashCode => Object.hashAll([
    id.hashCode,
    status.hashCode,
    retryCount.hashCode,
    cancellationSyncPending.hashCode,
  ]);

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['id'] = nativeToJson<String>(id);
    json['status'] = nativeToJson<String>(status);
    json['retryCount'] = nativeToJson<int>(retryCount);
    json['cancellationSyncPending'] = nativeToJson<bool>(
      cancellationSyncPending,
    );
    return json;
  }

  CancelBuildJobResultJob({
    required this.id,
    required this.status,
    required this.retryCount,
    required this.cancellationSyncPending,
  });
}

@immutable
class CancelBuildJobData {
  final int cancelled;
  final CancelBuildJobResult? result;
  CancelBuildJobData.fromJson(dynamic json)
    : cancelled = nativeFromJson<int>(json['cancelled']),
      result = json['result'] == null
          ? null
          : CancelBuildJobResult.fromJson(json['result']);
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final CancelBuildJobData otherTyped = other as CancelBuildJobData;
    return cancelled == otherTyped.cancelled && result == otherTyped.result;
  }

  @override
  int get hashCode => Object.hashAll([cancelled.hashCode, result.hashCode]);

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['cancelled'] = nativeToJson<int>(cancelled);
    if (result != null) {
      json['result'] = result!.toJson();
    }
    return json;
  }

  CancelBuildJobData({
    required this.cancelled,
    this.result,
  });
}

@immutable
class CancelBuildJobVariables {
  final String teamId;
  final String id;
  final int expectedRetryCount;
  @Deprecated(
    'fromJson is deprecated for Variable classes as they are no longer required for deserialization.',
  )
  CancelBuildJobVariables.fromJson(Map<String, dynamic> json)
    : teamId = nativeFromJson<String>(json['teamId']),
      id = nativeFromJson<String>(json['id']),
      expectedRetryCount = nativeFromJson<int>(json['expectedRetryCount']);
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final CancelBuildJobVariables otherTyped = other as CancelBuildJobVariables;
    return teamId == otherTyped.teamId &&
        id == otherTyped.id &&
        expectedRetryCount == otherTyped.expectedRetryCount;
  }

  @override
  int get hashCode => Object.hashAll([
    teamId.hashCode,
    id.hashCode,
    expectedRetryCount.hashCode,
  ]);

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['teamId'] = nativeToJson<String>(teamId);
    json['id'] = nativeToJson<String>(id);
    json['expectedRetryCount'] = nativeToJson<int>(expectedRetryCount);
    return json;
  }

  CancelBuildJobVariables({
    required this.teamId,
    required this.id,
    required this.expectedRetryCount,
  });
}
