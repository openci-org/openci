import 'package:postgres/postgres.dart';
import 'package:supabase/supabase.dart';
import 'package:test/test.dart';

import 'local_supabase.dart';
import 'team_fixture.dart';

void main() {
  final fixture = TeamFixture();
  late Connection db;
  setUpAll(() async {
    await fixture.setUp();
    await fixture.connectRepository(fixture.sharedTeam);
    await fixture.connectRepository(fixture.aliceTeam);
    db = await Connection.openFromUrl(
      '${(await localConfig)['DB_URL']}?sslmode=disable',
    );
    addTearDown(db.close);
  });

  const spec = {
    'name': 'Flutter CI',
    'branch': 'release/v3.2',
    'push': ['format', 'analyze'],
    'pullRequest': ['analyze', 'test'],
  };
  const columns = 'id,repository_id,version,path,spec';
  Matcher rejected(String code) => throwsA(
    isA<PostgrestException>().having((e) => e.code, 'SQLSTATE', code),
  );
  final denied = rejected('42501');
  final conflict = rejected('PT409');

  Future<Map<String, dynamic>> save(
    SupabaseClient client,
    String team,
    String path, {
    int repo = 3,
    Map<String, dynamic>? draft,
    Object data = spec,
  }) => client.rpc<Map<String, dynamic>>(
    'save_flow_draft',
    params: {
      'p_team_id': team,
      'p_repository_id': repo,
      'p_id': draft?['id'],
      'p_version': draft?['version'],
      'p_path': path,
      'p_spec': data,
    },
  );

  Future<void> remove(SupabaseClient client, String team, Map draft) =>
      client.rpc<void>(
        'delete_flow_draft',
        params: {
          'p_team_id': team,
          'p_repository_id': draft['repository_id'],
          'p_id': draft['id'],
          'p_version': draft['version'],
        },
      );

  Future<List<Map<String, dynamic>>> read(SupabaseClient client, String team) =>
      client.from('flow_drafts').select(columns).eq('team_id', team);

  test(
    'read and write require membership and an authorized team repository',
    () async {
      final team = fixture.aliceTeam;
      const path = 'genuineci/main.dart';
      final draft = await save(fixture.alice, team, path);
      expect(await read(fixture.alice, team), contains(equals(draft)));
      expect(await read(fixture.bob, team), isEmpty);
      await expectLater(read(fixture.anon, team), denied);
      await expectLater(save(fixture.anon, team, path), denied);
      await expectLater(save(fixture.bob, team, path), denied);
      await expectLater(save(fixture.alice, team, path, repo: 4), denied);
      await expectLater(remove(fixture.bob, team, draft), denied);
      await expectLater(
        remove(fixture.alice, fixture.sharedTeam, draft),
        conflict,
      );

      final table = fixture.alice.from('flow_drafts');
      await expectLater(table.insert({'team_id': team}), denied);
      await expectLater(
        table.update({'version': 42}).eq('id', draft['id']),
        denied,
      );
      await expectLater(table.delete().eq('id', draft['id']), denied);
      await remove(fixture.alice, team, draft);
    },
  );

  test(
    'duplicates and stale writes or deletes cannot overwrite a newer draft',
    () async {
      final team = fixture.sharedTeam;
      const path = 'openci/apps/dashboard/ci.dart';
      final draft = await save(fixture.alice, team, path);
      expect(draft['version'], 1);
      await expectLater(save(fixture.bob, team, path), conflict);
      final changed = await save(
        fixture.bob,
        team,
        'openci/new.dart',
        draft: draft,
        data: {...spec, 'name': '新しいビルド 🚀'},
      );
      expect(changed['id'], draft['id']);
      expect(changed['version'], 2);
      await expectLater(
        save(fixture.alice, team, path, draft: draft),
        conflict,
      );
      await expectLater(remove(fixture.alice, team, draft), conflict);
      expect(await read(fixture.alice, team), contains(equals(changed)));
      await remove(fixture.bob, team, changed);
      await expectLater(remove(fixture.bob, team, changed), conflict);
      await expectLater(
        save(fixture.alice, team, path, draft: changed),
        conflict,
      );
    },
  );

  test(
    'only one of two concurrent edits can advance the same version',
    () async {
      final team = fixture.sharedTeam;
      final draft = await save(fixture.alice, team, 'genuineci/race.dart');
      Future<bool> edit(SupabaseClient client, String path) async {
        try {
          await save(client, team, path, draft: draft);
          return true;
        } on PostgrestException catch (error) {
          expect(error.code, 'PT409');
          return false;
        }
      }

      final writes = await Future.wait([
        edit(fixture.alice, 'genuineci/alice.dart'),
        edit(fixture.bob, 'genuineci/bob.dart'),
      ]);
      expect(writes.where((ok) => ok), hasLength(1));
      final current = (await read(
        fixture.alice,
        team,
      )).singleWhere((row) => row['id'] == draft['id']);
      expect(current['version'], 2);
      expect(
        current['path'],
        writes.first ? 'genuineci/alice.dart' : 'genuineci/bob.dart',
      );
      await remove(fixture.alice, team, current);
    },
  );

  test(
    'removing membership immediately hides drafts and denies edits',
    () async {
      final team = fixture.sharedTeam;
      const path = 'genuineci/guest.dart';
      final draft = await save(fixture.bob, team, path);
      await fixture.revokeBobMemberships();
      expect(await read(fixture.bob, team), isEmpty);
      await expectLater(save(fixture.bob, team, path, draft: draft), denied);
      await expectLater(remove(fixture.bob, team, draft), denied);
      await remove(fixture.alice, team, draft);
    },
  );

  test('revoked connections and ambiguous IDs fail closed', () async {
    final team = fixture.aliceTeam;
    const path = 'genuineci/authorized.dart';
    final draft = await save(fixture.alice, team, path);
    final other = '$team.other.test';
    addTearDown(() async {
      await db.execute(
        r'delete from public.github_repositories where host=$1',
        parameters: [other],
      );
      await db.execute(
        r'update public.github_repositories set needs_authorization=false where team_id=$1',
        parameters: [team],
      );
    });
    await db.execute(
      r'update public.github_repositories set needs_authorization=true where team_id=$1',
      parameters: [team],
    );
    expect(await read(fixture.alice, team), isEmpty);
    await expectLater(save(fixture.alice, team, path, draft: draft), denied);
    await expectLater(remove(fixture.alice, team, draft), denied);
    await db.execute(
      r'''insert into public.github_repositories
      (team_id,host,app_id,repository_id,installation_id,owner_id,full_name,default_branch)
      values ($1,$2,1,3,8,9,'other/repo','main')''',
      parameters: [team, other],
    );
    expect(await read(fixture.alice, team), isEmpty);
    await expectLater(remove(fixture.alice, team, draft), conflict);
    await db.execute(
      r'update public.github_repositories set needs_authorization=false where team_id=$1',
      parameters: [team],
    );
    expect(await read(fixture.alice, team), isEmpty);
    await expectLater(save(fixture.alice, team, path), denied);
  });

  test(
    'rejects unsafe paths and anything outside the structured flow schema',
    () async {
      final team = fixture.aliceTeam;
      final invalid = rejected('23514');
      for (final path in [
        'other/ci.dart',
        'openci/../main.dart',
        'openci/.hidden.dart',
        'genuineci/lib/main.dart',
        'openci/test/main.dart',
        'genuineci/generated/ci.dart',
        'genuineci/tool/ci.dart',
        'openci//ci.dart',
        'openci/main.sh',
        'openci/${'x' * 250}.dart',
      ]) {
        await expectLater(
          save(fixture.alice, team, path),
          invalid,
          reason: path,
        );
      }
      for (final value in [
        <String, dynamic>{},
        [],
        {...spec, 'code': 'arbitrary'},
        {...spec, 'name': 1},
        for (final name in [
          '',
          '  ',
          ' Leading',
          'Trailing　',
          'a\n',
          'b\u0085',
          'a\u202e',
          '🚀' * 65,
        ])
          {...spec, 'name': name},
        for (final branch in [
          '',
          'HEAD',
          '-main',
          'feat/.private',
          'feat/ci.lock',
          'feat/',
          'a..b',
          'a//b',
          'a.',
          'a' * 129,
        ])
          {...spec, 'branch': branch},
        {...spec, 'push': [], 'pullRequest': []},
        {
          ...spec,
          'push': ['test', 'test'],
        },
        {
          ...spec,
          'pullRequest': ['shell'],
        },
        {
          ...spec,
          'push': [null],
        },
        {...spec, 'push': 'format'},
      ]) {
        await expectLater(
          save(fixture.alice, team, 'genuineci/invalid.dart', data: value),
          invalid,
        );
      }
    },
  );
}
