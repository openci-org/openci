import 'package:postgres/postgres.dart';
import 'package:supabase/supabase.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'local_supabase.dart';

class TeamFixture {
  static const uuid = Uuid();
  final sharedTeam = uuid.v4();
  final aliceTeam = uuid.v4();
  final bobTeam = uuid.v4();
  late Connection _db;
  late SupabaseClient _admin;
  late SupabaseClient anon;
  late SupabaseClient alice;
  late String aliceId;
  late SupabaseClient bob;
  late String bobId;

  late Map<String, dynamic> _config;

  SupabaseClient _client([String key = 'ANON_KEY']) {
    final client = SupabaseClient(_config['API_URL'], _config[key]);
    addTearDown(client.dispose);
    return client;
  }

  Future<User> createAccount({
    String? password,
    bool verified = true,
    bool banned = false,
  }) async {
    final email = '${uuid.v4()}@example.test';
    final response = await _admin.auth.admin.createUser(
      AdminUserAttributes(
        email: email,
        password: password ?? uuid.v4(),
        emailConfirm: verified,
        banDuration: banned ? '1h' : null,
      ),
    );
    final user = response.user!;
    addTearDown(() => _admin.auth.admin.deleteUser(user.id));
    return user;
  }

  Future<String> _createUser(SupabaseClient client) async {
    final password = uuid.v4();
    final user = await createAccount(password: password);
    await client.auth.signInWithPassword(email: user.email, password: password);
    return user.id;
  }

  Future<void> setUp() async {
    _config = await localConfig;
    _admin = _client('SERVICE_ROLE_KEY');
    anon = _client();
    alice = _client();
    aliceId = await _createUser(alice);
    bob = _client();
    bobId = await _createUser(bob);

    // Prepare unrelated teams and memberships outside the client API.
    _db = await Connection.openFromUrl('${_config['DB_URL']}?sslmode=disable');
    addTearDown(() => _db.close());
    final ids = [sharedTeam, aliceTeam, bobTeam];
    await _db.execute(
      r"insert into public.teams (id, name) values ($1, 'Shared'), ($2, 'Alice'), ($3, 'Bob')",
      parameters: ids,
    );
    addTearDown(() async {
      await _db.execute(
        r'delete from public.teams where id in ($1, $2, $3)',
        parameters: ids,
      );
    });
    await _db.execute(
      r'insert into public.team_members (team_id, user_id) values ($1, $4), ($1, $5), ($2, $4), ($3, $5)',
      parameters: [...ids, aliceId, bobId],
    );
  }

  Future<SupabaseClient> newUser() async {
    final client = _client();
    final id = await _createUser(client);
    deleteTeamOnTearDown(id);
    return client;
  }

  String temporaryTeamId() {
    final id = uuid.v4();
    deleteTeamOnTearDown(id);
    return id;
  }

  Future<bool> teamExists(String id) async {
    final rows = await _db.execute(
      r'select 1 from public.teams where id = $1',
      parameters: [id],
    );
    return rows.isNotEmpty;
  }

  void deleteTeamOnTearDown(String id) {
    addTearDown(() async {
      await _db.execute(
        r'delete from public.teams where id = $1',
        parameters: [id],
      );
    });
  }

  Future<void> connectRepository(String teamId) async {
    await _db.execute(
      r"""insert into public.github_repositories
        (team_id, host, app_id, installation_id, repository_id, owner_id, full_name, default_branch)
        values ($1, $2, 1, 2, 3, 4, 'org/app', 'main')""",
      parameters: [teamId, '$teamId.example.test'],
    );
  }

  // Seed only the member-visible data, without dispatching a real build.
  Future<String> createBuild(String teamId, {bool queued = false}) async {
    final job = uuid.v4();
    await _db.execute(
      r'insert into public.build_jobs (id, team_id, status) values ($1, $2, $3)',
      parameters: [job, teamId, queued ? 'queued' : 'running'],
    );
    if (!queued) {
      await _db.execute(
        r'''with run as (
          insert into public.build_runs (team_id, job_id) values ($1, $2)
          returning id
        ), step as (
          insert into public.build_steps (team_id, run_id, position)
          select $1, id, 1 from run returning id, run_id
        )
        insert into public.build_log_chunks (team_id, run_id, step_id, sequence, entries)
        select $1, run_id, id, 1, '[{"stream":"stdout","text":"hello"}]' from step''',
        parameters: [teamId, job],
      );
    }
    return job;
  }

  Future<void> removeMemberships(String userId) async {
    await _db.execute(
      r'delete from public.team_members where user_id = $1',
      parameters: [userId],
    );
  }

  Future<void> revokeBobMemberships() async {
    await removeMemberships(bobId);
    addTearDown(() async {
      await _db.execute(
        r'insert into public.team_members (team_id, user_id) values ($1, $3), ($2, $3)',
        parameters: [sharedTeam, bobTeam, bobId],
      );
    });
  }
}
