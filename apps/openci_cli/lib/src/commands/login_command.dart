import 'package:args/command_runner.dart';
import 'package:cli_util/cli_logging.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../auth/cloud_profile.dart';
import '../auth/firebase_auth_client.dart';
import '../auth/supabase_api.dart';
import '../credential_store/credential_config.dart';
import '../credential_store/credential_store.dart';
import '../i18n/i18n.dart';
import 'login/login_with_firebase.dart';
import 'login/login_with_supabase.dart';
import 'login/read_login_credentials.dart';

class LoginCommand extends Command<int> {
  @override
  final String name = 'login';

  @override
  String get description => t.login.description;

  final Logger _logger;
  final CredentialStore _credentialStore;
  final http.Client? _client;
  final Duration _timeout;
  final Future<LoginCredentials?> Function() _readCredentials;
  final OtpReader _readOtp;

  LoginCommand({
    Logger? logger,
    CredentialStore? credentialStore,
    @visibleForTesting http.Client? client,
    @visibleForTesting Duration timeout = const Duration(seconds: 10),
    @visibleForTesting
    Future<LoginCredentials?> Function() readCredentials = readLoginCredentials,
    @visibleForTesting OtpReader? readOtp,
  }) : _logger = logger ?? Logger.standard(),
       _credentialStore = credentialStore ?? CredentialStore(),
       _client = client,
       _timeout = timeout,
       _readCredentials = readCredentials,
       _readOtp =
           readOtp ?? ((sendOtp) => readLoginCredentials(sendOtp: sendOtp)) {
    argParser.addFlag(
      'local',
      abbr: 'l',
      negatable: false,
      help: t.login.flags.local,
    );
    argParser
      ..addOption('server', help: t.login.flags.server)
      ..addOption('team-id', help: t.login.flags.teamId)
      ..addOption('supabase-url', help: t.login.flags.supabaseUrl)
      ..addOption(
        'supabase-publishable-key',
        help: t.login.flags.supabasePublishableKey,
      )
      ..addOption('firebase-api-key', help: t.login.flags.firebaseApiKey);
  }

  @override
  Future<int> run() async {
    if (argResults!.rest.isNotEmpty) usageException(t.login.noArguments);
    final args = argResults!;
    final firebase = [
      'server',
      'local',
      'firebase-api-key',
    ].any(args.wasParsed);
    final customSupabase =
        args.wasParsed('supabase-url') ||
        args.wasParsed('supabase-publishable-key');
    final team = args.option('team-id')?.trim();
    if (customSupabase && firebase) usageException(t.login.supabaseOptions);
    if (team == '') usageException(t.login.emptyTeamId);
    if (!firebase) {
      final profile = customSupabase
          ? AuthProfile(
              authType: 'supabase',
              serverUrl: args.option('supabase-url')?.trim() ?? '',
              supabasePublishableKey: args
                  .option('supabase-publishable-key')
                  ?.trim(),
            )
          : cloudProfile;
      try {
        supabaseUri(profile, '/auth/v1/otp');
      } on FormatException {
        usageException(t.login.supabaseOptions);
      }
      final client = _client ?? http.Client();
      try {
        return await loginWithSupabase(
          profile: profile,
          teamId: team,
          store: _credentialStore,
          logger: _logger,
          readOtp: _readOtp,
          client: client,
          timeout: _timeout,
        );
      } finally {
        client.close();
      }
    }
    final String serverUrl;
    final String apiKey;
    final String? teamId;
    final String? emulatorHost;
    if (argResults!.flag('local')) {
      if ([
        'server',
        'team-id',
        'firebase-api-key',
      ].any(argResults!.wasParsed)) {
        usageException(t.login.localOptionsConflict);
      }
      serverUrl = 'http://localhost:8080';
      apiKey = 'demo-openci-api-key';
      teamId = 'test-team';
      emulatorHost = '127.0.0.1:9099';
    } else {
      final server = Uri.tryParse(args.option('server')?.trim() ?? '');
      if (server == null ||
          server.scheme != 'https' ||
          server.host.isEmpty ||
          server.userInfo.isNotEmpty ||
          server.hasQuery ||
          server.hasFragment) {
        usageException(t.login.serverRequired);
      }
      serverUrl = server.toString().replaceFirst(RegExp(r'/+$'), '');
      apiKey = args.option('firebase-api-key')?.trim() ?? '';
      teamId = team;
      emulatorHost = null;
      if (apiKey.isEmpty || apiKey == legacyCloudApiKey) {
        usageException(t.login.emptyOptions);
      }
    }
    final client = _client ?? http.Client();
    try {
      return await loginWithFirebase(
        serverUrl: serverUrl,
        firebaseApiKey: apiKey,
        teamId: teamId,
        emulatorHost: emulatorHost,
        store: _credentialStore,
        logger: _logger,
        readCredentials: _readCredentials,
        client: client,
        timeout: _timeout,
      );
    } finally {
      client.close();
    }
  }
}
