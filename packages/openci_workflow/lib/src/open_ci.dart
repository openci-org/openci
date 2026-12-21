import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart';

import 'android_emulator.dart' as android;
import 'apksim.dart' as apksim;
import 'cache/cache_ci.dart';
import 'ci_trigger.dart';
import 'command_runner.dart';
import 'dart/dart_ci.dart';
import 'firebase/firebase_ci.dart';
import 'firebase_hosting/firebase_hosting_ci.dart';
import 'flutter/flutter_ci.dart';
import 'flutter/flutter_version.dart';
import 'github_ci.dart';
import 'ios_simulator.dart' as ios;
import 'machine_type.dart';
import 'npm/npm_ci.dart';
import 'pub_dev/pub_dev_ci.dart';
import 'pull_request_ci.dart';
import 'secret.dart';
import 'shorebird/shorebird_ci.dart';
import 'vp/vp_ci.dart';
import 'workflow_context.dart';
import 'workspace_directory.dart';

/// A Flutter test entrypoint and the secrets it needs in the shared APK.
typedef IntegrationTestTarget = (String, List<Secret>);

class OpenCI {
  /// Whether newer PR revisions supersede older runs by default.
  static const defaultCancelPreviousRuns = true;

  OpenCI({
    required this.workflowName,
    required List<CITrigger> ciTriggers,
    this.machine = MachineType.macOsLatest,
    this.flutterVersion,
    this.cancelPreviousRuns = defaultCancelPreviousRuns,
    this.currentWorkingDirectory,
    required this.workspacePath,
    @visibleForTesting WorkflowContext? context,
    @visibleForTesting
    Future<void> Function(String command, {required String workingDirectory})
        commandRunner =
        runCommand,
  }) : ciTriggers = List.unmodifiable(ciTriggers),
       _contextOverride = context,
       _runCommand = commandRunner;

  final String workflowName;

  /// Events that can start this workflow. Any matching trigger schedules a run.
  final List<CITrigger> ciTriggers;
  final MachineType machine;

  /// Cancel older eligible runs of this workflow on the same pull request.
  ///
  /// The planner applies this when it schedules a different commit. Pass a
  /// literal `false` to [init] to let each revision finish.
  final bool cancelPreviousRuns;

  /// Flutter release selected by CI before resolving the workflow dependencies.
  ///
  /// Pass an enum literal such as [FlutterVersion.v3_47_8] to [init].
  /// When omitted, CI uses the image's default SDK. Local runs use the current SDK.
  final FlutterVersion? flutterVersion;
  final String? currentWorkingDirectory;
  final String workspacePath;

  final WorkflowContext? _contextOverride;

  /// The event and checkout for this execution, read once on first access.
  ///
  /// Local execution returns [LocalContext]. A CI executor that does not supply
  /// context throws on access, without affecting workflows that never read it.
  late final WorkflowContext context =
      _contextOverride ?? WorkflowContext.fromEnvironment(Platform.environment);

  /// The team-scoped number assigned to this run by the server.
  ///
  /// Reads `OPENCI_RUN_NUMBER` without allocating a number or making a request.
  /// Throws a [StateError] if the variable is missing or is not a positive
  /// decimal integer. Set it explicitly when running a workflow locally.
  int get runNumber {
    final value = Platform.environment['OPENCI_RUN_NUMBER'];
    final number = value == null ? null : int.tryParse(value, radix: 10);
    if (number == null || number <= 0) {
      throw StateError(
        'OPENCI_RUN_NUMBER must be set to a positive decimal integer.',
      );
    }
    return number;
  }

  final Future<void> Function(
    String command, {
    required String workingDirectory,
  })
  _runCommand;

  late final DartCI dart = DartCI(run);
  late final NpmCI npm = NpmCI(run);
  late final VpCI vp = VpCI(run);

  /// Reuses individual files across runs of the same pull request.
  late final CacheCI cache = CacheCI(
    resolveWorkingDirectory(currentWorkingDirectory),
  );

  late final PubDevCI pubDev = PubDevCI(
    commandRunner: _runCommand,
    resolveDirectory: (dir) =>
        resolveWorkingDirectory(dir ?? currentWorkingDirectory),
  );

  late final FlutterCI flutter = FlutterCI(run);

  /// Deploys static sites to Firebase Hosting, including expiring PR previews.
  late final FirebaseHostingCI firebaseHosting = FirebaseHostingCI(
    (dir) => resolveWorkingDirectory(dir ?? currentWorkingDirectory),
  );

  /// Deploys Firebase resources, including Cloud Functions.
  late final FirebaseCI firebase = FirebaseCI(
    (dir) => resolveWorkingDirectory(dir ?? currentWorkingDirectory),
  );

  late final GitHubCI github = GitHubCI(() => context);

  final PullRequestCI pullRequest = const PullRequestCI();

  late final ShorebirdCI shorebird = ShorebirdCI(run);

  static Future<OpenCI> init({
    required String workflowName,
    required List<CITrigger> ciTriggers,
    MachineType machine = MachineType.macOsLatest,
    FlutterVersion? flutterVersion,
    bool cancelPreviousRuns = defaultCancelPreviousRuns,
    String? currentWorkingDirectory,
    String? workspacePath,
  }) async {
    final workspace = workspacePath ?? Directory.current.path;

    return OpenCI(
      workflowName: workflowName,
      ciTriggers: ciTriggers,
      machine: machine,
      flutterVersion: flutterVersion,
      cancelPreviousRuns: cancelPreviousRuns,
      currentWorkingDirectory: currentWorkingDirectory,
      workspacePath: workspace,
    );
  }

  Future<void> run(
    String command, {
    String? workingDirectory,
  }) async {
    final cwd = resolveWorkingDirectory(
      workingDirectory ?? currentWorkingDirectory,
    );
    await _runCommand(command, workingDirectory: cwd);
  }

  /// Runs one APK on Linux apksim. Supply either [target] with optional
  /// [secrets], or non-empty [targets] in registration order.
  ///
  /// All tests in the APK share one process and all compiled secrets.
  ///
  /// By default, the APK includes the runner's CA bundle. The test must load
  /// it from the asset path in `APKSIM_CA_ASSET`. Set [bundleRunnerCa] to
  /// false to skip bundling.
  ///
  /// [cacheBaseApk] opts into reuse of the unsigned Android base per [flavor]
  /// on supported Flutter 3.50.3 runners. PRs targeting the same branch share
  /// a base for matching workflows and build inputs. Default branch pushes
  /// can reuse bases saved by PRs targeting that branch, even before merge.
  /// Only enable this if you trust those PRs to supply native code and assets.
  /// Other runners build with Gradle.
  Future<void> runIntegrationTest({
    String? target,
    List<IntegrationTestTarget>? targets,
    String? flavor,
    List<Secret> secrets = const [],
    bool bundleRunnerCa = true,
    bool cacheBaseApk = false,
  }) async {
    if ((target == null) == (targets == null)) {
      throw ArgumentError('Pass exactly one of target or targets.');
    }
    if (targets != null && secrets.isNotEmpty) {
      throw ArgumentError('Declare secrets in each targets record.');
    }
    final entries = targets ?? [(target!, secrets)];
    if (entries.isEmpty || entries.any((entry) => entry.$1.trim().isEmpty)) {
      throw ArgumentError('Provide at least one non-empty test path.');
    }
    if (!Platform.isLinux || context is LocalContext) {
      throw StateError('Run in an isolated Linux CI checkout.');
    }
    await apksim.runIntegrationTest(
      this,
      project: resolveWorkingDirectory(currentWorkingDirectory),
      targets: entries,
      flavor: flavor,
      bundleRunnerCa: bundleRunnerCa,
      cacheBaseApk: cacheBaseApk,
    );
  }

  /// Starts a fresh headless Android emulator on Linux or macOS and waits for
  /// Android to finish booting. Pass [android.AndroidEmulator.id] to Flutter
  /// and call [android.AndroidEmulator.dispose] in a finally block.
  ///
  /// Defaults to a Pixel 2 with the API 35 Google APIs image for the host CPU.
  /// Each emulator requests 3 cores and 6 GiB of RAM on [MachineType.linuxLarge]
  /// and 2 cores and 1.5 GiB elsewhere. Android may raise the RAM request to
  /// the image minimum.
  /// A missing [systemImage] is installed with sdkmanager. Set [sdkRoot] to
  /// override the Android SDK detected from the environment or host defaults.
  Future<android.AndroidEmulator> launchAndroidEmulator({
    String device = 'pixel_2',
    String? systemImage,
    String? sdkRoot,
    Duration bootTimeout = const Duration(minutes: 5),
  }) => android.launchAndroidEmulator(
    device: device,
    memoryMiB: machine == MachineType.linuxLarge ? 6144 : 1536,
    cores: machine == MachineType.linuxLarge ? 3 : 2,
    systemImage: systemImage,
    sdkRoot: sdkRoot,
    bootTimeout: bootTimeout,
  );

  /// Creates a fresh iOS Simulator and waits until it has finished booting.
  ///
  /// Requires macOS, Xcode, and an installed compatible simulator runtime.
  /// [device] accepts a device type name or identifier. When [runtime] is
  /// omitted, Xcode chooses the newest installed runtime compatible with it.
  /// The default iPhone 17 Pro requires iOS 26 or later.
  ///
  /// Returns its UDID in [ios.IosSimulator.id]. Call [ios.IosSimulator.dispose]
  /// after use to shut down and delete it. Boot failures also trigger cleanup.
  Future<ios.IosSimulator> launchIosSimulator({
    String device = 'iPhone 17 Pro',
    String name = 'OpenCI Simulator',
    String? runtime,
    Duration bootTimeout = const Duration(minutes: 10),
  }) => ios.launchIosSimulator(
    device: device,
    name: name,
    runtime: runtime,
    bootTimeout: bootTimeout,
  );

  Future<File> createEnvFile(List<Secret> env) async {
    final contents = jsonEncode({
      for (final secret in env) secret.key: secret.value,
    });
    final random = Random.secure();
    final id = base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
    final file = File.fromUri(
      Directory.systemTemp.uri.resolve('openci-env-$id.json'),
    );
    await file.create(exclusive: true);
    try {
      final result = await Process.run('chmod', ['600', file.path]);
      if (result.exitCode != 0) {
        throw FileSystemException(
          'Could not restrict secret file permissions',
          file.path,
        );
      }
      return await file.writeAsString(contents);
    } catch (_) {
      await file.delete();
      rethrow;
    }
  }

  Future<void> placeFileFromBase64({
    required WorkspaceDirectory dir,
    required String fileName,
    required String base64Content,
  }) async {
    final List<int> bytes;
    try {
      bytes = base64Decode(base64Content);
    } on FormatException {
      throw const FormatException('Invalid Base64 content.');
    }
    final file = File(
      '${resolveWorkingDirectory(dir)}${Platform.pathSeparator}$fileName',
    );
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  @visibleForTesting
  String resolveWorkingDirectory([String? relativeCwd]) {
    if (relativeCwd == null || relativeCwd.isEmpty) return workspacePath;
    return '$workspacePath${Platform.pathSeparator}$relativeCwd';
  }
}
