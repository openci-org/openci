import 'dart:io';

import '../app_store_connect_keys.dart';
import '../ios_signing/apply_ios_provisioning_profiles.dart';
import '../ios_signing/fetch_ios_signing_files.dart';
import '../ios_signing/import_ios_signing_certificates.dart';
import '../ios_signing/initialize_ios_keychain.dart';
import '../ios_signing/write_ios_signing_secrets.dart';
import '../open_ci.dart';
import '../quote_shell_argument.dart';
import '../time_zone.dart';
import 'build_release_apk.dart';
import 'build_signed_ipa.dart';
import 'firebase_app_distribution/deploy_aab_to_firebase_app_distribution.dart'
    as firebase_aab;
import 'firebase_app_distribution/deploy_apk_to_firebase_app_distribution.dart'
    as firebase_apk;
import 'firebase_app_distribution/deploy_ipa_to_firebase_app_distribution.dart'
    as firebase;
import 'ios_builder.dart';
import 'ios_distribution_method.dart';
import 'play_console/deploy_aab_to_play_console.dart' as play_console;
import 'read_ios_build_settings.dart';
import 'testflight/app_encryption_declaration.dart' as encryption;
import 'testflight/deploy_ipa_to_testflight.dart' as testflight;
import 'testflight/testflight_export_compliance.dart';

class FlutterCI {
  const FlutterCI(this._run, {OpenCI? workflow}) : _workflow = workflow;

  final OpenCI? _workflow;

  final Future<void> Function(String command, {String? workingDirectory}) _run;

  Future<void> pubGet({String? dir, bool enforceLockfile = false}) => _run(
    enforceLockfile ? 'flutter pub get --enforce-lockfile' : 'flutter pub get',
    workingDirectory: dir,
  );

  Future<void> staticAnalysis({
    String? dir,
    // See https://github.com/dart-lang/tools/issues/249
    bool suppressAnalytics = true,
    bool fatalInfo = false,
    bool noFatalInfos = false,
    bool noFatalWarnings = false,
    bool noPub = false,
  }) => _run(
    [
      'flutter analyze',
      if (suppressAnalytics) '--suppress-analytics',
      if (fatalInfo) '--fatal-infos',
      if (noFatalInfos) '--no-fatal-infos',
      if (noFatalWarnings) '--no-fatal-warnings',
      if (noPub) '--no-pub',
    ].join(' '),
    workingDirectory: dir,
  );

  Future<void> unitTests({
    String? dir,
    TimeZone? tz,
    bool noPub = false,
    String? tags,
    String? excludeTags,
  }) => _run(
    [
      if (tz != null) 'TZ=${quoteShellArgument(tz.value)}',
      'flutter test',
      if (noPub) '--no-pub',
      if (tags != null) '--tags ${quoteShellArgument(tags)}',
      if (excludeTags != null)
        '--exclude-tags ${quoteShellArgument(excludeTags)}',
    ].join(' '),
    workingDirectory: dir,
  );

  Future<void> goldenTest({String? dir}) =>
      unitTests(dir: dir, noPub: true, tags: 'golden');

  /// Set [webContentHash] on supported Flutter versions to give changed
  /// assets and entrypoints new URLs when serving them with long cache lives.
  Future<void> buildWeb({
    String? dir,
    bool wasm = true,
    bool webContentHash = false,
    bool noPub = false,
    Map<String, String> dartDefines = const {},
  }) => _run(
    [
      'flutter build web --release',
      if (wasm) '--wasm',
      if (webContentHash) '--web-content-hash',
      if (noPub) '--no-pub',
      for (final entry in dartDefines.entries)
        '--dart-define ${quoteShellArgument('${entry.key}=${entry.value}')}',
    ].join(' '),
    workingDirectory: dir,
  );

  /// Builds a release APK for all default ABIs, or only ARM64 with [arm64Only].
  ///
  /// Set [isLightning] to reuse a base APK across supported Linux PR jobs
  /// targeting the same branch. Only enable this if you trust other PR
  /// authors in the repository to supply native code and bundled assets.
  /// Use a stable signing key and standard Flutter versioning. Native code
  /// and resources must be independent of [buildNumber] and external inputs.
  /// Other jobs and older runners build with Gradle.
  Future<void> buildApk({
    String? dir,
    String? flavor,
    Map<String, String> dartDefines = const {},
    String? buildNumber,
    bool arm64Only = false,
    bool isLightning = false,
  }) {
    final workflow = _workflow;
    if (isLightning && workflow != null) {
      return buildReleaseApk(
        workflow,
        project: workflow.resolveWorkingDirectory(
          dir ?? workflow.currentWorkingDirectory,
        ),
        flavor: flavor,
        dartDefines: dartDefines,
        buildNumber: buildNumber,
        arm64Only: arm64Only,
      );
    }
    return _run(
      [
        'flutter build apk',
        if (arm64Only) '--target-platform android-arm64',
        if (flavor != null) '--flavor ${quoteShellArgument(flavor)}',
        if (buildNumber != null)
          '--build-number ${quoteShellArgument(buildNumber)}',
        for (final entry in dartDefines.entries)
          '--dart-define ${quoteShellArgument('${entry.key}=${entry.value}')}',
      ].join(' '),
      workingDirectory: dir,
    );
  }

  Future<void> buildAab({
    String? dir,
    String? flavor,
    Map<String, String> dartDefines = const {},
  }) => _run(
    [
      'flutter build appbundle',
      if (flavor != null) '--flavor ${quoteShellArgument(flavor)}',
      for (final entry in dartDefines.entries)
        '--dart-define ${quoteShellArgument('${entry.key}=${entry.value}')}',
    ].join(' '),
    workingDirectory: dir,
  );

  Future<Uri> deployApkToFirebaseAppDistribution({
    required String apkPath,
    required String appId,
    required String serviceAccountJsonBase64,
    List<String> groups = const [],
    List<String> testers = const [],
    String? dir,
  }) => firebase_apk.deployApkToFirebaseAppDistribution(
    run: _run,
    apkPath: apkPath,
    appId: appId,
    serviceAccountJsonBase64: serviceAccountJsonBase64,
    groups: groups,
    testers: testers,
    dir: dir,
  );

  Future<void> deployAabToFirebaseAppDistribution({
    required String aabPath,
    required String appId,
    required String serviceAccountJsonBase64,
    List<String> groups = const [],
    List<String> testers = const [],
    String? dir,
  }) => firebase_aab.deployAabToFirebaseAppDistribution(
    run: _run,
    aabPath: aabPath,
    appId: appId,
    serviceAccountJsonBase64: serviceAccountJsonBase64,
    groups: groups,
    testers: testers,
    dir: dir,
  );

  Future<void> deployAabToPlayConsole({
    required String aabPath,
    required String packageName,
    required String serviceAccountJsonBase64,
    String track = 'internal',
    bool draft = false,
    String? dir,
  }) => play_console.deployAabToPlayConsole(
    run: _run,
    aabPath: aabPath,
    packageName: packageName,
    serviceAccountJsonBase64: serviceAccountJsonBase64,
    track: track,
    draft: draft,
    dir: dir,
  );

  /// Builds an unsigned iPhoneOS release archive for validation without
  /// requiring a signing identity. Returns the new Runner archive's path.
  /// Custom [dartDefines] require a full Flutter build.
  Future<String> buildIosArchive({
    String? dir,
    String? buildNumber,
    Map<String, String> dartDefines = const {},
    bool isLightning = false,
  }) async {
    final workflow = _workflow;
    if (workflow == null) throw StateError('An OpenCI workflow is required.');
    final project = workflow.resolveWorkingDirectory(
      dir ?? workflow.currentWorkingDirectory,
    );
    final archive = '$project/build/ios/archive/Runner.xcarchive';
    final runner = File('$archive/Products/Applications/Runner.app/Runner');
    final previous = await runner.stat();
    if (!isLightning ||
        dartDefines.isNotEmpty ||
        !await tryIosBuilder(
          workflow,
          dir: dir,
          buildNumber: buildNumber,
        )) {
      await _run(
        [
          'flutter build ipa --release --no-codesign',
          if (buildNumber != null)
            '--build-number ${quoteShellArgument(buildNumber)}',
          for (final entry in dartDefines.entries)
            '--dart-define ${quoteShellArgument('${entry.key}=${entry.value}')}',
        ].join(' '),
        workingDirectory: dir,
      );
    }
    final result = await runner.stat();
    if (result.type != FileSystemEntityType.file ||
        result.size == 0 ||
        (previous.type == FileSystemEntityType.file &&
            result.changed == previous.changed)) {
      throw StateError('Flutter did not produce a new iOS archive.');
    }
    return archive;
  }

  /// Set [isLightning] to reuse a native archive across trusted same-repo
  /// macOS PRs. Only enable this if all PR authors may supply native code.
  /// Nonstandard build options and unsupported runners use Flutter directly.
  Future<String> buildIpa({
    required IosDistributionMethod distributionMethod,
    required AppStoreConnectKeys ascKeys,
    required String certificatePrivateKey,
    String? dir,
    String? flavor,
    Map<String, String> dartDefines = const {},
    List<String> dartDefineFromFiles = const [],
    String? buildNumber,
    List<String> additionalArguments = const [],
    bool isLightning = false,
  }) async {
    for (final argument in additionalArguments) {
      final option = argument.split('=').first;
      if (const {
        '--export-options-plist',
        '--export-method',
        '--no-codesign',
      }.contains(option)) {
        throw ArgumentError.value(
          option,
          'additionalArguments',
          'IPA signing and export options are managed by buildIpa.',
        );
      }
    }
    final credentials = await writeIosSigningSecrets(
      ascKeys: ascKeys,
      certificatePrivateKey: certificatePrivateKey,
    );
    final arguments = [
      if (flavor != null) ...['--flavor', flavor],
      for (final entry in dartDefines.entries) ...[
        '--dart-define',
        '${entry.key}=${entry.value}',
      ],
      for (final file in dartDefineFromFiles) ...[
        '--dart-define-from-file',
        file,
      ],
      if (buildNumber != null) ...['--build-number', buildNumber],
      ...additionalArguments,
    ];
    await _run(
      [
        'flutter build ios',
        ...arguments.map(quoteShellArgument),
        '--release --config-only --no-codesign',
      ].join(' '),
      workingDirectory: dir,
    );
    final settings = await readIosBuildSettings(run: _run, dir: dir);
    await initializeIosKeychain(run: _run, dir: dir);
    await fetchIosSigningFiles(
      run: _run,
      credentials: credentials,
      bundleId: settings.bundleId,
      distributionMethod: distributionMethod,
      dir: dir,
    );
    await importIosSigningCertificates(run: _run, dir: dir);
    final exportOptionsPlistPath = await applyIosProvisioningProfiles(
      run: _run,
      distributionMethod: distributionMethod,
      dir: dir,
    );
    return buildSignedIpa(
      run: _run,
      tryRunner:
          isLightning &&
              _workflow != null &&
              flavor == null &&
              dartDefines.isEmpty &&
              dartDefineFromFiles.isEmpty &&
              additionalArguments.isEmpty
          ? () => tryIosBuilder(
              _workflow,
              dir: dir,
              buildNumber: buildNumber,
              bundleId: settings.bundleId,
              exportOptionsPlist: exportOptionsPlistPath,
            )
          : null,
      exportOptionsPlistPath: exportOptionsPlistPath,
      ipaDirectory: settings.ipaDirectory,
      arguments: arguments,
      dir: dir,
    );
  }

  Future<void> deployIpaToTestFlight({
    required String ipaPath,
    required AppStoreConnectKeys ascKeys,
    TestFlightExportCompliance? exportCompliance,
    String? dir,
    Duration processingTimeout = const Duration(minutes: 30),
  }) => testflight.deployIpaToTestFlight(
    run: _run,
    ipaPath: ipaPath,
    ascKeys: ascKeys,
    exportCompliance: exportCompliance,
    dir: dir,
    processingTimeout: processingTimeout,
  );

  Future<void> applyTestFlightExportCompliance({
    required String buildId,
    required AppStoreConnectKeys ascKeys,
    required TestFlightExportCompliance exportCompliance,
  }) => encryption.applyTestFlightExportCompliance(
    buildId: buildId,
    ascKeys: ascKeys,
    exportCompliance: exportCompliance,
  );

  Future<Uri> deployIpaToFirebaseAppDistribution({
    required String ipaPath,
    required String serviceAccountJsonBase64,
    String? appId,
    List<String> groups = const [],
    List<String> testers = const [],
    String? releaseNotes,
    String? dir,
  }) => firebase.deployIpaToFirebaseAppDistribution(
    run: _run,
    ipaPath: ipaPath,
    serviceAccountJsonBase64: serviceAccountJsonBase64,
    appId: appId,
    groups: groups,
    testers: testers,
    releaseNotes: releaseNotes,
    dir: dir,
  );
}
