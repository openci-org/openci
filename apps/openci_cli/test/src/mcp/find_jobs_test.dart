import 'package:http/testing.dart';
import 'package:openci_cli_plus/src/credential_store/credential_config.dart';
import 'package:openci_cli_plus/src/mcp/build_api.dart';
import 'package:openci_cli_plus/src/mcp/find_jobs.dart';
import 'package:test/test.dart';

final sha = 'a' * 40;
const pr = 'https://github.com/Org/App/pull/7';

void main() {
  test(
    'rejects ambiguous and invalid search input before an API request',
    () async {
      final api = BuildApi(
        const AuthProfile(),
        MockClient((_) => throw StateError('unexpected request')),
      );
      for (final args in [
        <String, Object?>{},
        {'repository': 'Org/App'},
        {'commit_sha': sha},
        {'pr_url': pr, 'repository': 'Org/App'},
        {'pr_url': 'https://github.com/Org/App/pull/-7'},
        {'pr_url': 'http://github.com/Org/App/pull/7'},
        {'pr_url': 'https://user:password@github.com/Org/App/pull/7'},
      ]) {
        await expectLater(
          findJobs(api, args),
          throwsA(isA<BuildReadException>()),
        );
      }
    },
  );
}
