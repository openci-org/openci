import 'package:args/command_runner.dart';
import 'package:cli_util/cli_logging.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../auth/cloud_profile.dart';
import '../auth/supabase_api.dart';
import '../credential_store/credential_config.dart';
import '../credential_store/credential_store.dart';
import '../i18n/i18n.dart';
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
  final OtpReader _readOtp;

  LoginCommand({
    Logger? logger,
    CredentialStore? credentialStore,
    @visibleForTesting http.Client? client,
    @visibleForTesting Duration timeout = const Duration(seconds: 10),
    @visibleForTesting OtpReader? readOtp,
  }) : _logger = logger ?? Logger.standard(),
       _credentialStore = credentialStore ?? CredentialStore(),
       _client = client,
       _timeout = timeout,
       _readOtp =
           readOtp ?? ((sendOtp) => readLoginCredentials(sendOtp: sendOtp)) {
    argParser
      ..addOption('team-id', help: t.login.flags.teamId)
      ..addOption('supabase-url', help: t.login.flags.supabaseUrl)
      ..addOption(
        'supabase-publishable-key',
        help: t.login.flags.supabasePublishableKey,
      );
  }

  @override
  Future<int> run() async {
    if (argResults!.rest.isNotEmpty) usageException(t.login.noArguments);
    final args = argResults!;
    final customSupabase =
        args.wasParsed('supabase-url') ||
        args.wasParsed('supabase-publishable-key');
    final team = args.option('team-id')?.trim();
    if (team == '') usageException(t.login.emptyTeamId);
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
}
