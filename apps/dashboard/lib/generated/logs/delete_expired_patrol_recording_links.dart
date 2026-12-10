part of 'logs.dart';

class DeleteExpiredPatrolRecordingLinksVariablesBuilder {
  final FirebaseDataConnect _dataConnect;
  DeleteExpiredPatrolRecordingLinksVariablesBuilder(
    this._dataConnect,
  );
  Deserializer<DeleteExpiredPatrolRecordingLinksData> dataDeserializer =
      (dynamic json) =>
          DeleteExpiredPatrolRecordingLinksData.fromJson(jsonDecode(json));

  Future<OperationResult<DeleteExpiredPatrolRecordingLinksData, void>>
  execute() {
    return ref().execute();
  }

  MutationRef<DeleteExpiredPatrolRecordingLinksData, void> ref() {
    return _dataConnect.mutation(
      "DeleteExpiredPatrolRecordingLinks",
      dataDeserializer,
      emptySerializer,
      null,
    );
  }
}

@immutable
class DeleteExpiredPatrolRecordingLinksData {
  final int buildRunRecording_deleteMany;
  DeleteExpiredPatrolRecordingLinksData.fromJson(dynamic json)
    : buildRunRecording_deleteMany = nativeFromJson<int>(
        json['buildRunRecording_deleteMany'],
      );
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other.runtimeType != runtimeType) {
      return false;
    }

    final DeleteExpiredPatrolRecordingLinksData otherTyped =
        other as DeleteExpiredPatrolRecordingLinksData;
    return buildRunRecording_deleteMany ==
        otherTyped.buildRunRecording_deleteMany;
  }

  @override
  int get hashCode => buildRunRecording_deleteMany.hashCode;

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {};
    json['buildRunRecording_deleteMany'] = nativeToJson<int>(
      buildRunRecording_deleteMany,
    );
    return json;
  }

  DeleteExpiredPatrolRecordingLinksData({
    required this.buildRunRecording_deleteMany,
  });
}
