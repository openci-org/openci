import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cli_util/cli_logging.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../auth/firebase_project_id.dart';
import '../credential_store/credential_config.dart';
import '../credential_store/credential_store.dart';
import '../credential_store/read_authenticated_profile.dart';
import 'apply_result.dart';
import 'golden_api.dart';
import 'workspace.dart';

Future<int> updateGoldens(
  Directory directory,
  CredentialStore credentials,
  Logger logger,
) async {
  final client = http.Client();
  try {
    Future<AuthProfile> profile() async {
      final active = await readAuthenticatedProfile(credentials);
      if (active == null || !active.hasUserSession || active.teamId.isEmpty) {
        throw const FormatException('Select an OpenCI team with openci login.');
      }
      return active;
    }

    final active = await profile();
    final workspace = await GoldenWorkspace.open(directory);
    final api = GoldenApi(profile, client);
    await runGoldenUpdate(
      workspace,
      active.teamId,
      active.isSupabase ? active.serverUrl : firebaseProjectId(active),
      api,
      logger.stdout,
    );
    return 0;
  } on FormatException catch (error) {
    logger.stderr(error.message);
  } on FileSystemException catch (error) {
    logger.stderr(
      'Could not update golden files: ${error.message} ${error.path ?? ''}',
    );
  } on HttpException catch (error) {
    logger.stderr(error.message);
  } on Exception {
    // HTTP client exceptions can include signed storage URLs.
    logger.stderr(
      'Golden update interrupted. Rerun openci --update-goldens to resume.',
    );
  } finally {
    client.close();
  }
  return 1;
}

Future<void> runGoldenUpdate(
  GoldenWorkspace workspace,
  String team,
  String project,
  GoldenApi api,
  void Function(String) report, {
  Duration pollInterval = const Duration(seconds: 3),
}) async {
  final common = {'teamId': team, 'repository': workspace.repository};
  final prepare = await api.call({...common, 'action': 'prepare'});
  final key = sha256.convert(
    utf8.encode(
      jsonEncode([
        project,
        prepare['uid'],
        team,
        workspace.repository,
        workspace.package,
      ]),
    ),
  );
  final state = await checkedFile(
    workspace.root,
    '.dart_tool/openci-goldens/$key.json',
  );
  final lock = await checkedFile(
    workspace.root,
    '.dart_tool/openci-goldens/$key.lock',
  );
  await lock.parent.create(recursive: true);
  final handle = await lock.open(mode: FileMode.append);
  try {
    await handle.lock(FileLock.exclusive);
    final cached = await state.exists()
        ? jsonDecode(await state.readAsString()) as Map
        : null;
    var snapshot = await workspace.snapshot(
      cached == null ? prepare['base'] as String? : cached['base'] as String?,
    );
    final resume = cached != null && cached['sha'] == snapshot.digest;
    if (!resume && cached != null && snapshot.base != prepare['base']) {
      snapshot = await workspace.snapshot(prepare['base'] as String?);
    }
    final random = Random.secure();
    final requestId = resume
        ? cached['requestId'] as String
        : List.generate(
            16,
            (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join();
    final request = {...common, 'requestId': requestId};
    final source = {
      ...request,
      'sha': snapshot.digest,
      'size': snapshot.compressed.length,
      'base': snapshot.base,
      'package': workspace.package,
      'flutter': workspace.flutterVersion,
    };
    Future<void> save(bool started) async {
      final storage = await state.parent.createTemp('pending-');
      try {
        final temp = File('${storage.path}/request.json');
        await temp.writeAsString(
          jsonEncode({
            'sha': snapshot.digest,
            'base': snapshot.base,
            'requestId': requestId,
            'started': started,
          }),
          flush: true,
        );
        await temp.rename(state.path);
      } finally {
        await storage.delete(recursive: true);
      }
    }

    if (!resume || cached['started'] != true) {
      await save(false);
      final upload = await api.call({...source, 'action': 'upload'});
      await api.upload(upload['url'], snapshot.compressed);
      final job = await api.call({...source, 'action': 'start'});
      await save(true);
      report('Linux golden job ${job['id']}');
    }
    String? lastStatus;
    final limit = DateTime.now().add(const Duration(minutes: 65));
    while (DateTime.now().isBefore(limit)) {
      final job = await api.call({...request, 'action': 'status'});
      final status = job['status'] as String;
      if (status != lastStatus) report(status);
      lastStatus = status;
      if (status == 'SUCCESS') {
        final bytes = await api.download(job['url']);
        if ((await workspace.snapshot(snapshot.base)).digest !=
            snapshot.digest) {
          throw const FormatException(
            'Working tree changed while Linux was rendering. Run the command again.',
          );
        }
        final paths = await applyGoldenResult(
          workspace.packageDirectory,
          snapshot.baselines,
          bytes,
        );
        await state.delete();
        for (final path in paths) {
          report(path);
        }
        report('Updated ${paths.length} golden PNG(s).');
        return;
      }
      if (['FAILURE', 'CANCELLED', 'TIMED_OUT', 'EXPIRED'].contains(status)) {
        await state.delete();
        throw FormatException(
          'Linux golden job ${job['id'] ?? requestId} ended with $status.',
        );
      }
      if (status == 'CARD_REQUIRED') {
        throw const FormatException(
          'Set up billing for the active team, then rerun the command.',
        );
      }
      await Future<void>.delayed(pollInterval);
    }
    throw const FormatException(
      'Linux job is still pending. Rerun the command to resume.',
    );
  } finally {
    await handle.close();
  }
}
