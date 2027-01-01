import 'package:dashboard/dashboard/flow_spec.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FlowDraft {
  const FlowDraft({
    required this.id,
    required this.repositoryId,
    required this.version,
    required this.path,
    required this.spec,
  });

  final String id;
  final int repositoryId;
  final int version;
  final String path;
  final FlowSpec spec;

  factory FlowDraft.fromJson(Map<String, dynamic> json) {
    if (json
        case {
          'id': final String id,
          'repository_id': final int repositoryId,
          'version': final int version,
          'path': final String path,
          'spec': final Map<String, dynamic> spec,
        }
        when id.isNotEmpty &&
            repositoryId > 0 &&
            version > 0 &&
            FlowDrafts.validPath(path)) {
      return FlowDraft(
        id: id,
        repositoryId: repositoryId,
        version: version,
        path: path,
        spec: FlowSpec.fromJson(spec),
      );
    }
    throw const FormatException('Invalid flow draft');
  }
}

/// The path is taken, or the draft has changed since the editor opened.
class FlowDraftConflict implements Exception {
  const FlowDraftConflict();
}

class FlowDrafts {
  FlowDrafts(this._client, this._teamId)
    : _userId = _client.auth.currentUser?.id;

  final SupabaseClient _client;
  final String _teamId;
  final String? _userId;

  // Keep this subset of planner paths in sync with the flow_drafts constraint.
  static final _path = RegExp(
    r'^(genuineci|openci)/(?!(generated|lib|test|tool)/)'
    r'([A-Za-z0-9_-]+/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*\.dart$',
  );

  static bool validPath(String path) =>
      path.length <= 255 && !path.contains('..') && _path.hasMatch(path);

  void _checkSession() {
    if (_userId == null || _client.auth.currentUser?.id != _userId) {
      throw AuthSessionMissingException();
    }
  }

  Future<List<FlowDraft>> list() async {
    final drafts = <FlowDraft>[];
    while (true) {
      _checkSession();
      var query = _client
          .from('flow_drafts')
          .select('id,repository_id,version,path,spec')
          .eq('team_id', _teamId);
      if (drafts.isNotEmpty) query = query.gt('id', drafts.last.id);
      final page = await query.order('id', ascending: true).count();
      _checkSession();
      drafts.addAll(page.data.map(FlowDraft.fromJson));
      if (page.data.isEmpty || page.data.length >= page.count) return drafts;
    }
  }

  Future<FlowDraft> save({
    FlowDraft? original,
    required int repositoryId,
    required String path,
    required FlowSpec spec,
  }) async {
    if (!validPath(path)) throw const FormatException('Invalid workflow path');
    if (original != null && original.repositoryId != repositoryId) {
      throw const FlowDraftConflict();
    }
    final row = await _write<Map<String, dynamic>>('save_flow_draft', {
      'p_repository_id': repositoryId,
      'p_id': original?.id,
      'p_version': original?.version,
      'p_path': path,
      'p_spec': spec.toJson(),
    });
    return FlowDraft.fromJson(row);
  }

  Future<void> delete(FlowDraft draft) => _write<void>('delete_flow_draft', {
    'p_repository_id': draft.repositoryId,
    'p_id': draft.id,
    'p_version': draft.version,
  });

  Future<T> _write<T>(String action, Map<String, dynamic> fields) async {
    _checkSession();
    try {
      final result = await _client.rpc<T>(
        action,
        params: {'p_team_id': _teamId, ...fields},
      );
      _checkSession();
      return result;
    } on PostgrestException catch (error) {
      if (error.code == 'PT409') throw const FlowDraftConflict();
      rethrow;
    }
  }
}
