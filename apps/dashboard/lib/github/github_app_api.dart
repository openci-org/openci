import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dashboard/github/github_auth_native.dart'
    if (dart.library.js_interop) 'package:dashboard/github/github_auth_web.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

typedef GitHubRepository = ({
  int repositoryId,
  int installationId,
  String name,
  String? host,
  String branch,
  bool needsAuthorization,
});
typedef GitHubSelection = ({
  String reference,
  List<GitHubRepository> repositories,
});

class GitHubAppApi {
  GitHubAppApi(
    this._client,
    this._teamId, {
    Future<Uri> Function(Uri) authorize = openGitHub,
  }) : _authorize = authorize,
       _userId = _client.auth.currentUser?.id;
  final Future<Uri> Function(Uri) _authorize;
  final SupabaseClient _client;
  final String _teamId;
  final String? _userId;

  Uri _url(String path) =>
      Uri.parse(_client.rest.url).resolve('../functions/v1/github-app/$path');

  void _checkUser() {
    if (_userId == null || _client.auth.currentUser?.id != _userId) {
      throw AuthSessionMissingException();
    }
  }

  Future<List<GitHubRepository>> connected() async {
    _checkUser();
    final rows = await _client
        .from('github_repositories')
        .select(
          'repository_id,installation_id,full_name,host,default_branch,needs_authorization',
        )
        .eq('team_id', _teamId)
        .order('full_name');
    _checkUser();
    return [
      for (final row in rows)
        (
          repositoryId: row['repository_id'] as int,
          installationId: row['installation_id'] as int,
          name: row['full_name'] as String,
          host: row['host'] as String?,
          branch: row['default_branch'] as String,
          needsAuthorization: row['needs_authorization'] as bool,
        ),
    ];
  }

  Future<Map<String, dynamic>> _call(
    String action,
    Map<String, dynamic> data,
  ) async {
    _checkUser();
    final response = await _client.functions.invoke(
      'github-app',
      body: {'teamId': _teamId, 'action': action, ...data},
    );
    _checkUser();
    return response.data as Map<String, dynamic>;
  }

  static GitHubRepository _repository(Map<String, dynamic> row) => (
    repositoryId: row['repositoryId'] as int,
    installationId: row['installationId'] as int,
    name: row['fullName'] as String,
    host: null,
    branch: row['defaultBranch'] as String,
    needsAuthorization: false,
  );

  GitHubSelection _selection(Map<String, dynamic> data) => (
    reference: data['reference'] as String,
    repositories: (data['repositories'] as List)
        .cast<Map<String, dynamic>>()
        .map(_repository)
        .toList(),
  );

  Future<GitHubSelection?> authenticate({int? renewId}) async {
    _checkUser();
    final random = Random.secure();
    String encode(List<int> bytes) =>
        base64UrlEncode(bytes).replaceAll('=', '');
    String nonce() => encode(List.generate(32, (_) => random.nextInt(256)));
    final state = "${kIsWeb ? 'w' : 'n'}-${nonce()}";
    final verifier = nonce();
    final url = _url('authorize').replace(
      queryParameters: {
        'state': state,
        'code_challenge': encode(sha256.convert(utf8.encode(verifier)).bytes),
      },
    );
    final Uri callback;
    try {
      callback = await _authorize(url);
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED') return null;
      rethrow;
    }
    final values = Uri.splitQueryString(callback.fragment);
    // Firebase Hosting removes the .html suffix when cleanUrls is enabled.
    final expected = kIsWeb
        ? callback.origin == Uri.base.origin &&
              (callback.path == '/github-auth.html' ||
                  callback.path == '/github-auth')
        : callback.scheme == 'genuineci' && callback.host == 'github-auth';
    if (!expected || values['state'] != state) throw const FormatException();
    if (values.containsKey('error')) return null;
    return _selection(
      await _call('exchange', {
        'code': values['code']!,
        'verifier': verifier,
        'renewId': ?renewId,
      }),
    );
  }

  Future<GitHubSelection> refresh(String reference) async =>
      _selection(await _call('candidates', {'reference': reference}));

  Future<GitHubRepository> confirm(
    String reference,
    GitHubRepository repo, {
    required bool ciConsent,
  }) async {
    final data = await _call('confirm', {
      'reference': reference,
      'repositoryId': repo.repositoryId,
      'installationId': repo.installationId,
      if (ciConsent) 'ciConsent': true,
    });
    return _repository(data['repository'] as Map<String, dynamic>);
  }

  Future<void> cancel(String reference) async {
    try {
      await _call('cancel', {'reference': reference});
    } catch (_) {
      // Unfinished sessions expire after ten minutes.
    }
  }

  Future<bool> settings() => launchUrl(
    _url('settings'),
    mode: LaunchMode.externalApplication,
    webOnlyWindowName: '_blank',
  );
}
