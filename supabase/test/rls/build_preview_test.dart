import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  setUpAll(fixture.setUp);
  const preview = {
    'url': 'https://example--openci-pr-7-abc.web.app/',
    'expiresAt': '2099-01-01T12:34:56.123456Z',
  };

  Future<Map<String, dynamic>?> read(SupabaseClient client, String id) =>
      client.rpc<Map<String, dynamic>?>(
        'build_preview',
        params: {'p_job_id': id},
      );

  test('Only current team members can read the link and expiry', () async {
    final shared = await fixture.createPreview(fixture.sharedTeam, {
      ...preview,
      'internal': 'hidden',
    });
    final private = await fixture.createPreview(fixture.aliceTeam, preview);
    await expectLater(
      read(fixture.anon, shared),
      throwsA(
        isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
      ),
    );
    expect(await read(fixture.bob, private), isNull);
    expect(await read(fixture.bob, shared), preview);
    await fixture.revokeBobMemberships();
    expect(await read(fixture.bob, shared), isNull);
  });

  test('Only successful same-repository PRs expose previews', () async {
    final team = fixture.sharedTeam;
    for (final id in [
      await fixture.createPreview(team, preview, fork: true),
      await fixture.createPreview(team, preview, pull: null),
      await fixture.createPreview(team, preview, pull: 8),
      await fixture.createPreview(team, preview, status: 'failed'),
      await fixture.createBuild(team),
    ]) {
      expect(await read(fixture.alice, id), isNull);
    }
  });

  test('Invalid or expired Hosting metadata is ignored', () async {
    for (final change in [
      {'url': 'https://example--openci-pr-7-abc.web.app.evil.test'},
      {'expiresAt': '2000-01-01T00:00:00.000Z'},
      {'expiresAt': '2099-02-31T00:00:00.000Z'},
      {'expiresAt': 'infinity'},
    ]) {
      final id = await fixture.createPreview(fixture.sharedTeam, {
        ...preview,
        ...change,
      });
      expect(await read(fixture.alice, id), isNull, reason: change.toString());
    }
  });
}
