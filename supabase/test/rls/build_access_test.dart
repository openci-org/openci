import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  final denied = throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', '42501'),
  );
  late String sharedJob;
  late String aliceJob;

  setUpAll(() async {
    await fixture.setUp();
    sharedJob = await fixture.createBuild(fixture.sharedTeam);
    aliceJob = await fixture.createBuild(fixture.aliceTeam);
  });

  for (final table in [
    'build_jobs',
    'build_runs',
    'build_steps',
    'build_log_chunks',
  ]) {
    test('Only current team members can read $table', () async {
      await expectLater(fixture.anon.from(table).select(), denied);
      final rows = fixture.bob.from(table);
      expect(await rows.select().eq('team_id', fixture.aliceTeam), isEmpty);
      expect(
        await rows.select().eq('team_id', fixture.sharedTeam),
        hasLength(1),
      );
      await fixture.revokeBobMemberships();
      expect(await rows.select().eq('team_id', fixture.sharedTeam), isEmpty);
    });

    test('Members cannot write directly to $table', () async {
      final rows = fixture.alice.from(table);
      final team = fixture.aliceTeam;
      final change = table == 'build_log_chunks'
          ? {'entries': []}
          : {'status': 'succeeded'};
      await expectLater(rows.insert({'team_id': team}), denied);
      await expectLater(rows.update(change).eq('team_id', team), denied);
      await expectLater(rows.delete().eq('team_id', team), denied);
    });
  }

  Future<bool> cancel(SupabaseClient client, String job) =>
      client.rpc<bool>('cancel_build', params: {'p_job_id': job});

  test(
    'Anonymous, unrelated and former members cannot cancel a build',
    () async {
      await expectLater(cancel(fixture.anon, sharedJob), denied);
      await expectLater(cancel(fixture.bob, aliceJob), denied);
      await fixture.revokeBobMemberships();
      await expectLater(cancel(fixture.bob, sharedJob), denied);
    },
  );

  test('A member can request cancellation of a running job', () async {
    expect(await cancel(fixture.bob, sharedJob), isTrue);
    final job = await fixture.alice
        .from('build_jobs')
        .select()
        .eq('id', sharedJob)
        .single();
    expect(job['status'], 'running');
    expect(job['cancel_requested_at'], isNotNull);
    expect(job['finished_at'], isNull);
  });

  test('Cancelling a queued job finishes it exactly once', () async {
    final id = await fixture.createBuild(fixture.bobTeam, queued: true);
    expect(await cancel(fixture.bob, id), isTrue);
    expect(await cancel(fixture.bob, id), isFalse);
    final job = await fixture.bob
        .from('build_jobs')
        .select()
        .eq('id', id)
        .single();
    expect(job['status'], 'cancelled');
    expect(job['finished_at'], isNotNull);
  });
}
