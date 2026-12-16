import '../app_store_connect_keys.dart';
import '../ios_signing/apply_ios_provisioning_profiles.dart';
import '../ios_signing/fetch_ios_signing_files.dart';
import '../ios_signing/import_ios_signing_certificates.dart';
import '../ios_signing/initialize_ios_keychain.dart';
import '../ios_signing/write_ios_signing_secrets.dart';
import '../quote_shell_argument.dart';
import '../time_zone.dart';
import 'build_signed_ipa.dart';
import 'firebase_app_distribution/deploy_aab_to_firebase_app_distribution.dart'
    as firebase_aab;
import 'firebase_app_distribution/deploy_apk_to_firebase_app_distribution.dart'
    as firebase_apk;
import 'firebase_app_distribution/deploy_ipa_to_firebase_app_distribution.dart'
    as firebase;
import 'ios_distribution_method.dart';
import 'play_console/deploy_aab_to_play_console.dart' as play_console;
import 'read_ios_build_settings.dart';
import 'testflight/app_encryption_declaration.dart' as encryption;
import 'testflight/deploy_ipa_to_testflight.dart' as testflight;
import 'testflight/testflight_export_compliance.dart';

/// A debug APK relative to the Flutter project that produced it.
final class IntegrationTestApk {
  const IntegrationTestApk._(this.path, this.target, this.dir);

  final String path;
  final String target;
  final String? dir;
}

class FlutterCI {
  const FlutterCI(this._run);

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

  Future<void> buildWeb({String? dir, bool wasm = true, bool noPub = false}) =>
      _run(
        [
          'flutter build web --release',
          if (wasm) '--wasm',
          if (noPub) '--no-pub',
        ].join(' '),
        workingDirectory: dir,
      );

  Future<void> buildApk({
    String? dir,
    String? flavor,
    Map<String, String> dartDefines = const {},
  }) => _run(
    [
      'flutter build apk',
      if (flavor != null) '--flavor ${quoteShellArgument(flavor)}',
      for (final entry in dartDefines.entries)
        '--dart-define ${quoteShellArgument('${entry.key}=${entry.value}')}',
    ].join(' '),
    workingDirectory: dir,
  );

  /// Builds a Flutter Drive bundle once for use by [runIntegrationTest].
  Future<IntegrationTestApk> buildApkForIntegrationTest({
    String target = 'integration_test/bundle.dart',
    String? dir,
    String? flavor,
    String? targetPlatform,
    String? dartDefineFromFile,
  }) async {
    await _run(
      [
        'flutter build apk --debug',
        '--target ${quoteShellArgument(target)}',
        if (flavor != null) '--flavor ${quoteShellArgument(flavor)}',
        if (targetPlatform != null)
          '--target-platform ${quoteShellArgument(targetPlatform)}',
        if (dartDefineFromFile != null)
          '--dart-define-from-file=${quoteShellArgument(dartDefineFromFile)}',
        '--dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false',
      ].join(' '),
      workingDirectory: dir,
    );
    final prefix = flavor == null ? '' : '${flavor.toLowerCase()}-';
    return IntegrationTestApk._(
      'build/app/outputs/flutter-apk/app-${prefix}debug.apk',
      target,
      dir,
    );
  }

  /// Runs a prebuilt APK on a connected Android device. The bundle must
  /// dispatch the initial route `/e2e/<scenario>` to the requested test.
  Future<void> runIntegrationTest({
    required IntegrationTestApk apk,
    required String scenario,
    String driver = 'test_driver/integration_test.dart',
    String? deviceId,
  }) {
    if (scenario.trim().isEmpty) {
      throw ArgumentError.value(scenario, 'scenario');
    }
    return _run(
      [
        'flutter drive',
        if (deviceId != null) '-d ${quoteShellArgument(deviceId)}',
        '--driver ${quoteShellArgument(driver)}',
        '--target ${quoteShellArgument(apk.target)}',
        '--use-application-binary ${quoteShellArgument(apk.path)}',
        '--route ${quoteShellArgument('/e2e/${Uri.encodeComponent(scenario)}')}',
      ].join(' '),
      workingDirectory: apk.dir,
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
