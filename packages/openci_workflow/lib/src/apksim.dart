import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'apk_builder.dart';
import 'cache/cache_client.dart';
import 'cache/lightning_helper.dart';
import 'define_file.dart';
import 'flutter/flutter_version.dart';
import 'open_ci.dart';
import 'workflow_context.dart';

Future<void> runIntegrationTest(
  OpenCI ci, {
  required String project,
  required List<IntegrationTestTarget> targets,
  String? flavor,
  Map<String, String> dartDefines = const {},
  required bool bundleRunnerCa,
  required bool cacheBaseApk,
}) async {
  final timer = Stopwatch()..start();
  final apk = await buildApk(
    ci,
    project: project,
    targets: targets,
    flavor: flavor,
    dartDefines: dartDefines,
    bundleRunnerCa: bundleRunnerCa,
    cacheBaseApk: cacheBaseApk,
  );
  if (cacheBaseApk) {
    stdout.writeln('APK cache | APK ready ${timer.elapsedMilliseconds} ms');
  }
  final home = await Directory.systemTemp.createTemp('openci-apksim-');
  try {
    timer.reset();
    if (cacheBaseApk && ci.context is CIContext) {
      await seedApksimTools(home, Platform.environment['HOME']);
    }
    await _runTest(home, apk, targets);
    if (cacheBaseApk) {
      stdout.writeln('APK cache | tests ${timer.elapsedMilliseconds} ms');
    }
  } finally {
    await home.delete(recursive: true);
  }
}

// Reuse the disposable Linux VM's installed tools. Keep CLI credentials,
// settings, lock files and simulator state out of the fresh test HOME.
Future<void> seedApksimTools(Directory home, String? runnerHome) async {
  if (runnerHome == null || !p.isAbsolute(runnerHome)) return;
  final cli = '$runnerHome/.android/cli';
  Future<bool> directory(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) ==
      FileSystemEntityType.directory;

  try {
    if (!await directory('$runnerHome/.android') || !await directory(cli)) {
      return;
    }
    for (final (group, version, suffix, marker) in [
      ('bundles', RegExp(r'^[a-f0-9]{40}$'), '', 'main.jar'),
      ('packs', RegExp(r'^\d+\.\d+\.\d+$'), '/apksim', 'bin/apksim'),
    ]) {
      final source = Directory('$cli/$group');
      if (!await directory(source.path)) continue;
      await for (final entry in source.list(followLinks: false)) {
        final name = p.basename(entry.path);
        if (entry is! Directory || !version.hasMatch(name)) continue;
        final path = '${entry.path}$suffix';
        if (!await directory(path) || !await File('$path/$marker').exists()) {
          continue;
        }
        await Link(
          '${home.path}/.android/cli/$group/$name$suffix',
        ).create(path, recursive: true);
      }
    }
  } on FileSystemException {
    // Android CLI can install missing tools in the temporary home as usual.
  }
}

Future<String> buildApk(
  OpenCI ci, {
  required String project,
  required List<IntegrationTestTarget> targets,
  String? flavor,
  Map<String, String> dartDefines = const {},
  required bool bundleRunnerCa,
  bool cacheBaseApk = false,
  String flutter = 'flutter',
  String runnerBuilder = '/opt/openci/bin/build-apk',
  Map<String, String>? environment,
  String caPath = '/etc/ssl/certs/ca-certificates.crt',
}) async {
  final suffix = flavor == null ? '' : '-${flavor.toLowerCase()}';
  final apk = '$project/build/app/outputs/flutter-apk/app$suffix-debug.apk';
  final secrets = targets.expand((entry) => entry.$2).toList();
  if (secrets.any((secret) => dartDefines.containsKey(secret.key))) {
    throw ArgumentError('A Dart define cannot override a secret.');
  }
  final defines = secrets.isEmpty && dartDefines.isEmpty
      ? null
      : await createDefineFile({
          ...dartDefines,
          for (final secret in secrets) secret.key: secret.value,
        });
  Directory? suite;
  try {
    var target = targets.first.$1;
    if (targets.length > 1) {
      suite = await Directory(
        '$project/integration_test',
      ).createTemp('openci_');
      target = p.relative('${suite.path}/main.dart', from: project);
      await File('$project/$target').writeAsString(
        _suiteSource(targets, project, suite.path),
      );
    }

    Future<void> build({String? asset}) async {
      final options = [
        '--debug',
        '--target-platform',
        'android-x64',
        '-t',
        target,
        if (flavor != null) ...['--flavor', flavor],
        if (defines != null) '--dart-define-from-file=${defines.path}',
        if (asset != null) '--dart-define=APKSIM_CA_ASSET=$asset',
        '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false',
      ];

      final env = environment ?? Platform.environment;
      final client = CacheClient.fromEnvironment(environment: env);
      if (cacheBaseApk &&
          ci.flutterVersion == FlutterVersion.v3_50_3 &&
          ci.context is CIContext &&
          env['ANDROID_HOME'] != null &&
          client != null &&
          (!client.usesSupabase || ci.context is PullRequestContext)) {
        // The Firebase executor also issues sessions on default branch pushes.
        // Pass only metadata and the usual Flutter options. Secret values
        // stay in the existing define file for the lifetime of this build.
        final metadata = jsonEncode({
          'workspace': p.absolute(ci.workspacePath),
          'flutterVersion': ci.flutterVersion!.value,
          'targets': targets.map((entry) => entry.$1).toList(),
          'bundleRunnerCa': bundleRunnerCa,
        });
        final built = await withLightningHelper(
          client: client,
          installed: runnerBuilder,
          sha256: env['OPENCI_LIGHTNING_SHA256'],
          run: (path) => runApkBuilder(
            path,
            ['v1', metadata, ...options],
            project: project,
            environment: environment,
          ),
        );
        if (built) {
          if (!await File(apk).exists()) {
            throw StateError('Runner did not produce an Android APK.');
          }
          return;
        }
        stdout.writeln('APK cache | runner unavailable, using Gradle');
      }

      // ci.run exits on failure, which would skip the cleanup below.
      final process = await Process.start(
        flutter,
        ['build', 'apk', ...options],
        workingDirectory: project,
        environment: environment,
        mode: ProcessStartMode.inheritStdio,
      );
      final status = await process.exitCode;
      if (status != 0) {
        throw StateError('Flutter APK build failed (exit $status).');
      }
    }

    if (bundleRunnerCa) {
      await _withRunnerCa(project, caPath, (asset) => build(asset: asset));
    } else {
      await build();
    }
  } finally {
    try {
      await defines?.delete();
    } finally {
      await suite?.delete(recursive: true);
    }
  }
  return apk;
}

String _suiteSource(
  List<IntegrationTestTarget> targets,
  String project,
  String directory,
) {
  String literal(String value) => jsonEncode(value).replaceAll(r'$', r'\$');

  final source = StringBuffer()
    ..writeln("import 'package:flutter_test/flutter_test.dart' show group;")
    ..writeln("import 'package:integration_test/integration_test.dart';");
  for (final (i, (path, _)) in targets.indexed) {
    final uri = p.toUri(p.relative(p.join(project, path), from: directory));
    source.writeln('import ${literal(uri.toString())} as suite$i;');
  }
  // Register the binding's tearDownAll outside the individual file groups.
  source
    ..writeln('void main() {')
    ..writeln('  IntegrationTestWidgetsFlutterBinding.ensureInitialized();');
  for (final (i, (path, _)) in targets.indexed) {
    source.writeln('  group(${literal(path)}, suite$i.main);');
  }
  return (source..writeln('}')).toString();
}

// Dart may not find Android's trusted roots in apksim.
Future<void> _withRunnerCa(
  String project,
  String caPath,
  Future<void> Function(String) build,
) async {
  const asset = 'integration_test/runner-ca.crt';
  final pubspec = File('$project/pubspec.yaml');
  final original = await pubspec.readAsString();
  const section = 'flutter:\n  assets:\n';
  if (!original.contains(section)) {
    throw StateError('Expected a flutter assets section in pubspec.yaml.');
  }
  final ca = File('$project/$asset');
  await ca.create(exclusive: true);
  try {
    await File(caPath).copy(ca.path);
    try {
      await pubspec.writeAsString(
        original.replaceFirst(section, '$section    - $asset\n'),
      );
      await build(asset);
    } finally {
      await pubspec.writeAsString(original);
    }
  } finally {
    await ca.delete();
  }
}

Future<void> _runTest(
  Directory home,
  String apk,
  List<IntegrationTestTarget> targets,
) async {
  const instanceName = 'openci';
  const cli = 'android';
  const args = ['--no-metrics', 'apksim', '--'];
  final env = {
    'HOME': home.path,
    'PATH': Platform.environment['PATH']!,
    'LANG': 'C.UTF-8',
    'ANDROID_CLI_APKSIM': '1',
    'ANDROID_CLI_DISABLE_ANALYTICS': '1',
    'CI': 'true',
    'XDG_RUNTIME_DIR': home.path,
    'EGL_PLATFORM': 'surfaceless',
    'LIBGL_ALWAYS_SOFTWARE': '1',
    'LP_NUM_THREADS': '2',
  };

  final sim = await Process.start(
    cli,
    [
      ...args, apk, '--instance', instanceName, '--headless', '--fresh',
      '--renderer', 'software', '--audio', 'null', '--timeout', '180',
      // Avoid the Impeller crash in Mesa for this debug APK only.
      '--', '--ez', 'enable-impeller', 'false',
    ],
    includeParentEnvironment: false,
    environment: env,
  );

  // Do not forward Firebase logs or widget dumps containing credentials.
  final output = sim.stdout.drain<void>();
  final result = ApksimResult(targets: targets.map((entry) => entry.$1));
  final lines = sim.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in lines) {
    final event = result.consume(line);
    if (event != null) stdout.writeln(event);
    if (event == 'All tests passed!' || event == 'Some tests failed.') {
      // Flutter leaves the activity open after reporting the suite result.
      await Process.run(
        cli,
        [...args, 'ctl', instanceName, 'quit'],
        includeParentEnvironment: false,
        environment: env,
      );
    }
  }
  await output;
  final status = await sim.exitCode;
  if (!result.passed(status)) {
    final detail = result.failure;
    throw StateError(
      'Flutter integration test failed (apksim exit $status)'
      '${detail == null ? '.' : ': $detail'}',
    );
  }
}

class ApksimResult {
  ApksimResult({Iterable<String> targets = const []})
    : _targets = targets.map(p.normalize).toList();

  final List<String> _targets;
  String? _current;
  String? _failureTarget;
  String? _location;
  String? _reason;
  bool _inException = false;

  // The descriptions, exception messages and stack prefixes can include user
  // data. Emit only configured paths, numeric locations and known diagnostics.
  static final _progress = RegExp(r'\d+:\d+ +\+\d+(?: [~-]\d+)*: (.*)$');
  static final _frame = RegExp(r'#\d+\s+.*\((.+):(\d+):(\d+)\)$');
  static final _exception = RegExp(
    r'The following (StateError|TestFailure|TimeoutException|FlutterError|'
    r'AssertionError|TypeError|RangeError|ArgumentError|FormatException|'
    r'FirebaseException|FirebaseAuthException|PlatformException|'
    r'MissingPluginException|SocketException|HandshakeException) was thrown',
  );

  String? get failure {
    final source = _location ?? _failureTarget;
    if (source == null && _reason == null) return null;
    return [?source, ?_reason].join(': ');
  }

  String? _diagnostic(String line) {
    final progress = _progress.firstMatch(line);
    if (progress != null) {
      _inException = false;
      final description = progress[1]!;
      for (final path in _targets) {
        if (description.startsWith('$path ') && path != _current) {
          _current = path;
          return 'Running $path';
        }
      }
    }
    if (line.contains('EXCEPTION CAUGHT BY FLUTTER TEST')) {
      _inException = true;
      _location = null;
      _reason = null;
      _failureTarget = _targets.length == 1 ? _targets.single : _current;
      return _failureTarget == null
          ? 'Flutter test exception'
          : 'Flutter test exception in $_failureTarget';
    }
    if (!_inException) return null;
    final type = _exception.firstMatch(line);
    if (type != null) return _reason = type[1]!;
    for (final reason in const [
      'Bad state: No element',
      'Bad state: Too many elements',
    ]) {
      if (line.endsWith(reason)) return _reason = reason;
    }
    final frame = _frame.firstMatch(line);
    if (frame == null || _location != null) return null;
    for (final path in _targets) {
      final file = frame[1]!;
      if (file == path ||
          file.endsWith('/$path') ||
          file.endsWith('/${p.toUri(path)}')) {
        _location = '$path:${frame[2]}:${frame[3]}';
        return '  at $_location';
      }
    }
    return null;
  }

  bool _completed = false;
  bool _failed = false;

  String? consume(String line) {
    if (line.contains('Fatal signal') || line.contains('FATAL EXCEPTION')) {
      _failed = true;
      return 'Android crashed';
    }
    if (line.contains('mmap failed')) return 'Dart memory mapping failed';
    if (line.contains('Timed out waiting for')) {
      if (_inException) _reason = 'Widget wait timed out';
      return 'Widget wait timed out';
    }
    if (line.endsWith(': Some tests failed.')) {
      _failed = true;
      return 'Some tests failed.';
    }
    if (line.endsWith(': All tests passed!')) {
      _completed = true;
      return 'All tests passed!';
    }
    return _diagnostic(line);
  }

  bool passed(int exitCode) => exitCode == 0 && _completed && !_failed;
}
