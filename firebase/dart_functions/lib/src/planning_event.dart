import 'dart:convert';

import 'github_webhook_payload.dart';

/// A permanent input error. Never includes webhook contents or source code.
class InvalidPlanningInput implements Exception {
  const InvalidPlanningInput(this.reason);
  final String reason;
}

class PlanningObservationSuperseded implements Exception {
  const PlanningObservationSuperseded([this.baseSha]);
  final String? baseSha;
}

class PlanningEvent {
  const PlanningEvent(
    this.webhook,
    this.repositoryId,
    this.ownerId, {
    this.baseSha,
    this.forkRepositoryId,
    this.beforeSha,
    this.isForced = false,
    this.isPullRequestClosed = false,
    this.revalidationTeamId,
    this.checkRerun,
  });

  final GitHubWebhookPayload webhook;
  final int repositoryId;
  final int ownerId;
  final String? baseSha;
  final int? forkRepositoryId;
  final String? beforeSha;
  final bool isForced;
  final bool isPullRequestClosed;
  final String? revalidationTeamId;
  final ({int id, int appId, DateTime? requestedAt})? checkRerun;
  bool get isBaseRevalidation => revalidationTeamId != null;

  void verifyHeadRepository(Object? repo) {
    if (repo is! Map<String, dynamic> ||
        repo['id'] is! int ||
        repo['id'] != (forkRepositoryId ?? repositoryId)) {
      throw const InvalidPlanningInput('untrusted_pull_request');
    }
  }

  PlanningEvent withRevalidationBase(String sha) {
    if (!isBaseRevalidation || !isCommitSha(sha)) _invalid();
    return PlanningEvent(
      webhook,
      repositoryId,
      ownerId,
      baseSha: sha,
      forkRepositoryId: forkRepositoryId,
      revalidationTeamId: revalidationTeamId,
    );
  }

  bool get isRelease => webhook.eventType == 'release';

  /// Release payloads have no commit SHA.
  PlanningEvent withReleaseCommit(String sha) {
    if (!isRelease || !isCommitSha(sha)) _invalid();
    return PlanningEvent(
      webhook.copyWith(commitSha: sha),
      repositoryId,
      ownerId,
    );
  }

  static PlanningEvent? parse(String eventType, String payload) {
    try {
      final raw = _object(jsonDecode(payload));
      if (eventType == 'push' && raw['deleted'] == true) return null;
      final isCheck = eventType == 'check_run' || eventType == 'check_suite';
      if (!isCheck &&
          !['push', 'pull_request', 'release'].contains(eventType)) {
        _invalid();
      }
      if (isCheck && raw['action'] != 'rerequested') return null;
      if (eventType == 'release' && raw['action'] != 'published') return null;
      if (eventType == 'pull_request' &&
          ![
            'opened',
            'synchronize',
            'reopened',
            'closed',
            'openci_base_changed',
          ].contains(raw['action']) &&
          !(raw['action'] == 'edited' &&
              raw['changes'] is Map<String, dynamic> &&
              (raw['changes'] as Map<String, dynamic>)['base'] is Map)) {
        return null;
      }
      final installationId = _positiveId(_object(raw['installation'])['id']);
      final repository = _object(raw['repository']);
      final repositoryId = _positiveId(repository['id']);
      final owner = _object(repository['owner']);
      final ownerId = _positiveId(owner['id']);
      for (final name in [owner['login'], repository['name']]) {
        if (!RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(_nonempty(name))) {
          _invalid();
        }
      }
      if (isCheck) {
        final check = _object(raw[eventType]);
        final sha = _nonempty(check['head_sha']);
        if (!isCommitSha(sha)) _invalid();
        DateTime? requestedAt;
        if (eventType == 'check_suite') {
          requestedAt = DateTime.parse(_nonempty(check['updated_at']));
        } else if (!isCompletedBuildCheck(check)) {
          return null;
        }
        return PlanningEvent(
          GitHubWebhookPayload(
            installationId: installationId,
            eventType: eventType,
            owner: owner['login'] as String,
            repo: repository['name'] as String,
            commitSha: sha,
            branch: '',
            triggerBranch: '',
            triggerType: eventType,
          ),
          repositoryId,
          ownerId,
          checkRerun: (
            id: _positiveId(check['id']),
            appId: _positiveId(_object(check['app'])['id']),
            requestedAt: requestedAt,
          ),
        );
      }
      if (eventType == 'release') {
        final release = _object(raw['release']);
        if (release['draft'] == true) return null;
        if (release['draft'] != false) _invalid();
        _positiveId(release['id']);
        final tag = _nonempty(release['tag_name']);
        if (!_validTag(tag)) _invalid();
        return PlanningEvent(
          GitHubWebhookPayload(
            installationId: installationId,
            eventType: 'release',
            owner: owner['login'] as String,
            repo: repository['name'] as String,
            // Never use target_commitish: it may be a moving branch or stale
            // metadata for a tag which already existed when published.
            commitSha: '',
            branch: 'refs/tags/$tag',
            triggerBranch: tag,
            triggerType: 'release',
            commitMessage: tag,
          ),
          repositoryId,
          ownerId,
        );
      }
      final String sha;
      int? forkRepositoryId;
      if (eventType == 'pull_request') {
        final pr = _object(raw['pull_request']);
        final head = _object(pr['head']);
        final base = _object(pr['base']);
        if (_positiveId(_object(base['repo'])['id']) != repositoryId) {
          _invalid();
        }
        // Closed PRs only need cleanup, even when the head was deleted.
        if (raw['action'] != 'closed') {
          final headId = _positiveId(_object(head['repo'])['id']);
          if (headId != repositoryId) forkRepositoryId = headId;
        }
        sha = _nonempty(head['sha']);
        _nonempty(head['ref']);
        _nonempty(base['ref']);
        _nonempty(pr['title']);
        _positiveId(raw['number']);
      } else {
        final ref = _nonempty(raw['ref']);
        if (!ref.startsWith('refs/heads/') && !ref.startsWith('refs/tags/')) {
          _invalid();
        }
        _nonempty(ref.startsWith('refs/heads/') ? ref.substring(11) : ref);
        sha = _nonempty(raw['after']);
        if (raw['head_commit'] != null) {
          final head = _object(raw['head_commit']);
          if (head['id'] != null && head['id'] != sha) _invalid();
        }
      }
      if (!isCommitSha(sha)) {
        _invalid();
      }
      final revalidate =
          eventType == 'pull_request' && raw['action'] == 'openci_base_changed';
      final baseSha = eventType == 'pull_request'
          ? _optionalSha(_object(_object(raw['pull_request'])['base'])['sha'])
          : null;
      if (revalidate && !isCommitSha(baseSha)) _invalid();
      final webhook = GitHubWebhookPayload.fromRawJson(
        eventType: eventType,
        rawJson: raw,
      );
      return PlanningEvent(
        forkRepositoryId != null
            ? webhook.copyWith(triggerType: 'fork_pull_request')
            : webhook,
        repositoryId,
        ownerId,
        baseSha: baseSha,
        forkRepositoryId: forkRepositoryId,
        revalidationTeamId: revalidate
            ? _nonempty(raw['openci_team_id'])
            : null,
        beforeSha: eventType == 'push' ? _optionalSha(raw['before']) : null,
        isForced: raw['forced'] == true,
        isPullRequestClosed:
            eventType == 'pull_request' && raw['action'] == 'closed',
      );
    } on FormatException {
      _invalid();
    } on TypeError {
      _invalid();
    }
  }
}

// A shared PR notice can replace a job's check in place, keeping its numeric ID.
bool isCompletedBuildCheck(Map<Object?, Object?> run) {
  final externalId = run['external_id'];
  return run['status'] == 'completed' &&
      run['conclusion'] != 'skipped' &&
      externalId is String &&
      !externalId.startsWith('shared-pr-');
}

bool isCommitSha(Object? sha) =>
    sha is String &&
    RegExp(r'^(?:[0-9a-f]{40}|[0-9a-f]{64})$').hasMatch(sha) &&
    !RegExp(r'^0+$').hasMatch(sha);

bool _validTag(String tag) =>
    tag != '@' &&
    !RegExp(r'[\x00-\x20\x7f~^:?*\[\\]').hasMatch(tag) &&
    !tag.contains('..') &&
    !tag.contains('@{') &&
    !tag.endsWith('.') &&
    tag
        .split('/')
        .every(
          (part) =>
              part.isNotEmpty &&
              !part.startsWith('.') &&
              !part.endsWith('.lock'),
        );

String? _optionalSha(Object? value) {
  if (value == null) return null;
  if (value is! String ||
      !RegExp(r'^(?:[0-9a-f]{40}|[0-9a-f]{64})$').hasMatch(value)) {
    _invalid();
  }
  return value;
}

Never _invalid() => throw const InvalidPlanningInput('invalid_payload');

Map<String, dynamic> _object(Object? value) =>
    value is Map<String, dynamic> ? value : _invalid();

String _nonempty(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : _invalid();

int _positiveId(Object? value) =>
    value is int && value > 0 && value <= 9007199254740991 ? value : _invalid();
