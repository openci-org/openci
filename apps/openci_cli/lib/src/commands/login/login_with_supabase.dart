import 'package:cli_util/cli_logging.dart';
import 'package:http/http.dart' as http;

import '../../auth/cloud_profile.dart';
import '../../auth/supabase_api.dart';
import '../../credential_store/credential_config.dart';
import '../../credential_store/credential_store.dart';
import '../../i18n/i18n.dart';
import '../../teams/teams_api.dart';
import '../switch/fetch_teams.dart';
import 'read_login_credentials.dart';

typedef OtpReader =
    Future<LoginCredentials?> Function(
      Future<void> Function(String email) sendOtp,
    );

Future<int> loginWithSupabase({
  required AuthProfile profile,
  required String? teamId,
  required CredentialStore store,
  required Logger logger,
  required OtpReader readOtp,
  required http.Client client,
  required Duration timeout,
}) async {
  try {
    final auth = SupabaseApi(profile, client, timeout: timeout);
    final input = await readOtp(auth.sendOtp);
    if (input == null) {
      logger.stderr(t.login.otpFailed);
      return 1;
    }
    final session = await auth.verifyOtp(input.email, input.password.trim());
    final api = TeamsApi(session, client: client, timeout: timeout);
    var teams = await fetchTeams(api);
    if (teams.isEmpty && teamId == null) {
      await api.supabase.request(
        '/rest/v1/rpc/ensure_initial_team',
        body: {
          'team_name': t.login.initialTeam(name: input.email.split('@').first),
        },
      );
      teams = await fetchTeams(api);
    }
    if (teams.isEmpty) {
      logger.stderr(t.login.noTeams);
      return 1;
    }
    if (teamId == null && teams.length > 1) {
      for (final team in teams) {
        logger.stdout(
          '${team.id} ${team.name}'.replaceAll(
            RegExp(r'[\x00-\x1f\x7f-\x9f]'),
            ' ',
          ),
        );
      }
      logger.stderr(t.login.teamRequired);
      return 1;
    }
    final selected = teamId ?? teams.single.id;
    if (!teams.any((team) => team.id == selected)) {
      logger.stderr(t.login.teamNotFound);
      return 1;
    }
    // Preserve the previously supported self-hosted Supabase profile.
    final profileName = isCloudSupabase(session) ? 'cloud' : 'supabase';
    try {
      await store.saveProfile(profileName, session.copyWith(teamId: selected));
    } catch (_) {
      logger.stderr(t.login.saveFailed);
      return 1;
    }
    logger.stdout(t.login.savedSuccess(profile: profileName));
    return 0;
  } on TeamsHttpException catch (error) {
    logger.stderr(t.login.requestFailed(status: error.statusCode));
  } catch (_) {
    logger.stderr(t.login.otpFailed);
  }
  return 1;
}
