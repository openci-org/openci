part of 'builds.dart';

class GetBuildJobRecordingsVariablesBuilder {
  String teamId;
  String jobId;

  final FirebaseDataConnect _dataConnect;
  GetBuildJobRecordingsVariablesBuilder(
    this._dataConnect, {
    required this.teamId,
    required this.jobId,
  });
  Deserializer<GetBuildJobRecordingsData> dataDeserializer = (dynamic json) =>
      GetBuildJobRecordingsData.fromJson(jsonDecode(json));
  Serializer<GetBuildJobRecordingsVariables> varsSerializer =
      (GetBuildJobRecordingsVariables vars) => jsonEncode(vars.toJson());
  Future<QueryResult<GetBuildJobRecordingsData, GetBuildJobRecordingsVariables>>
  execute({QueryFetchPolicy fetchPolicy = QueryFetchPolicy.preferCache}) {
    return ref().execute(fetchPolicy: fetchPolicy);
  }

  QueryRef<GetBuildJobRecordingsData, GetBuildJobRecordingsVariables> ref() {
    GetBuildJobRecordingsVariables vars = GetBuildJobRecordingsVariables(
      teamId: teamId,
      jobId: jobId,
    );
    return _dataConnect.query(
      "GetBuildJobRecordings",
      dataDeserializer,
      varsSerializer,
      vars,
    );
  }
}

@immutable
class GetBuildJobRecordingsRecordings {
  final String fileName;
  final Timestamp expiresAt;
  final String playbackUrl;
  final GetBuildJobRecordingsRecordingsRun run;
  GetBuildJobRecordingsRecordings.fromJson(dynamic json)
    : fileName = nativeFromJson<String>(json['fileName']),
      expiresAt = Timestamp.fromJson(json['expiresAt']),
      playbackUrl = nativeFromJson<String>(json['playbackUrl']),
      run = GetBuildJobRecordingsRecordingsRun.fromJson(json['run']);
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final GetBuildJobRecordingsRecordings otherTyped =
        other as GetBuildJobRecordingsRecordings;
    return fileName == otherTyped.fileName &&
        expiresAt == otherTyped.expiresAt &&
        playbackUrl == otherTyped.playbackUrl &&
        run == otherTyped.run;
  }

  @override
  int get hashCode => Object.hashAll([
    fileName.hashCode,
    expiresAt.hashCode,
    playbackUrl.hashCode,
    run.hashCode,
  ]);

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['fileName'] = nativeToJson<String>(fileName);
    json['expiresAt'] = expiresAt.toJson();
    json['playbackUrl'] = nativeToJson<String>(playbackUrl);
    json['run'] = run.toJson();
    return json;
  }

  GetBuildJobRecordingsRecordings({
    required this.fileName,
    required this.expiresAt,
    required this.playbackUrl,
    required this.run,
  });
}

@immutable
class GetBuildJobRecordingsRecordingsRun {
  final BigInt? runNumber;
  GetBuildJobRecordingsRecordingsRun.fromJson(dynamic json)
    : runNumber = json['runNumber'] == null
          ? null
          : bigIntFromJson(json['runNumber']);
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final GetBuildJobRecordingsRecordingsRun otherTyped =
        other as GetBuildJobRecordingsRecordingsRun;
    return runNumber == otherTyped.runNumber;
  }

  @override
  int get hashCode => runNumber.hashCode;

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    if (runNumber != null) {
      json['runNumber'] = bigIntToJson(runNumber);
    }
    return json;
  }

  GetBuildJobRecordingsRecordingsRun({
    this.runNumber,
  });
}

@immutable
class GetBuildJobRecordingsData {
  final List<GetBuildJobRecordingsRecordings> recordings;
  GetBuildJobRecordingsData.fromJson(dynamic json)
    : recordings = (json['recordings'] as List<dynamic>)
          .map((e) => GetBuildJobRecordingsRecordings.fromJson(e))
          .toList();
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final GetBuildJobRecordingsData otherTyped =
        other as GetBuildJobRecordingsData;
    return recordings == otherTyped.recordings;
  }

  @override
  int get hashCode => recordings.hashCode;

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['recordings'] = recordings.map((e) => e.toJson()).toList();
    return json;
  }

  GetBuildJobRecordingsData({
    required this.recordings,
  });
}

@immutable
class GetBuildJobRecordingsVariables {
  final String teamId;
  final String jobId;
  @Deprecated(
    'fromJson is deprecated for Variable classes as they are no longer required for deserialization.',
  )
  GetBuildJobRecordingsVariables.fromJson(Map<String, dynamic> json)
    : teamId = nativeFromJson<String>(json['teamId']),
      jobId = nativeFromJson<String>(json['jobId']);
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final GetBuildJobRecordingsVariables otherTyped =
        other as GetBuildJobRecordingsVariables;
    return teamId == otherTyped.teamId && jobId == otherTyped.jobId;
  }

  @override
  int get hashCode => Object.hashAll([teamId.hashCode, jobId.hashCode]);

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['teamId'] = nativeToJson<String>(teamId);
    json['jobId'] = nativeToJson<String>(jobId);
    return json;
  }

  GetBuildJobRecordingsVariables({
    required this.teamId,
    required this.jobId,
  });
}
