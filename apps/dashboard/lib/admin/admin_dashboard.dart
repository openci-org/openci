import 'dart:async';
import 'dart:math' as math;

import 'package:dashboard/admin/admin_data.dart';
import 'package:dashboard/app_strings.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

part 'first_ci.dart';
part 'notifications.dart';
part 'overview.dart';
part 'runs.dart';
part 'support.dart';
part 'usage.dart';

String _t(BuildContext context, String ja, String en) =>
    Localizations.localeOf(context).languageCode == 'ja' ? ja : en;

Future<T?> _push<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

typedef _Contact =
    Future<bool> Function(
      BuildContext context, {
      required String name,
      required String email,
      required String team,
      String? userId,
      AdminRun? run,
    });

const _purple = Color(0xff6750a4);
const _soft = Color(0xfff7f3fb);
const _green = Color(0xff006c4e);
const _red = Color(0xffba1a1a);
const _muted = Color(0xff49454f);
const _small = TextStyle(fontSize: 12, color: _muted);
const _caption = TextStyle(fontSize: 14, color: _muted);
const _title = TextStyle(fontSize: 16, fontWeight: FontWeight.w500);
const _arrow = Icon(Icons.chevron_right, size: 18, color: _muted);
const _gap = SizedBox(width: 12);

class AdminEntry extends StatelessWidget {
  const AdminEntry({super.key, required this.client});
  final SupabaseClient client;
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          onPressed: () => _push<void>(context, AdminDashboard(client: client)),
          child: Text(_t(context, '運営管理', 'Admin')),
        ),
        _AdminBell(client: client),
      ],
    );
  }
}

class AdminDashboard extends HookWidget {
  const AdminDashboard({super.key, required this.client});
  final SupabaseClient client;
  @override
  Widget build(BuildContext context) {
    final vsync = useSingleTickerProvider();
    final tabs = useMemoized(() => TabController(length: 4, vsync: vsync));
    useEffect(() => tabs.dispose, [tabs]);
    final filter = useState(0);
    final refresh = useState(0);
    final request = useMemoized(
      () async => AdminData.fromJson(
        await client.rpc<Map<String, dynamic>>('admin_dashboard'),
      ),
      [client, refresh.value],
    );
    final snapshot = useFuture(request, preserveState: false);
    final data = snapshot.data;
    Future<void> reload() async {
      refresh.value++;
    }

    Future<bool> contact(
      BuildContext context, {
      required String name,
      required String email,
      required String team,
      String? userId,
      AdminRun? run,
    }) async {
      final didContact = await _push<bool>(
        context,
        _SupportPage(
          name: name,
          email: email,
          team: team,
          run: run,
          confirm: () async {
            await client.rpc(
              'admin_set_contact',
              params: {
                if (run != null) 'p_run_id': run.id,
                'p_user_id': ?userId,
              },
            );
          },
        ),
      );
      if (didContact == true && context.mounted) await reload();
      return didContact == true;
    }

    void history(int index) {
      filter.value = index;
      tabs.animateTo(3);
    }

    void detail(AdminRun run) {
      if (data == null) return;
      unawaited(
        _push<void>(
          context,
          _RunDetail(
            incident: AdminIncident(data.history(run)),
            contact: contact,
            onFollow: () => tabs.animateTo(2),
          ),
        ),
      );
    }

    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: Colors.white,
        colorScheme: theme.colorScheme.copyWith(
          primary: _purple,
          surface: Colors.white,
          onSurface: const Color(0xff1d1b20),
          surfaceContainerLow: _soft,
        ),
        dividerTheme: const DividerThemeData(
          space: 1,
          thickness: 1,
          color: Color(0xffcac4d0),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          centerTitle: false,
          surfaceTintColor: Colors.transparent,
        ),
      ),
      child: Builder(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  children: [
                    _Header(
                      title: _t(context, '管理ダッシュボード', 'Admin dashboard'),
                      action: data == null
                          ? null
                          : TextButton(
                              onPressed: () async {
                                final changed = await _push<bool>(
                                  context,
                                  _Notifications(client: client, data: data),
                                );
                                if (changed == true && context.mounted) {
                                  await reload();
                                }
                              },
                              child: Text(_t(context, '通知設定', 'Alerts')),
                            ),
                    ),
                    if (data != null) ...[
                      TabBar(
                        controller: tabs,
                        onTap: (i) {
                          if (i == 3) filter.value = 0;
                        },
                        labelPadding: EdgeInsets.zero,
                        tabs: [
                          for (final label in [
                            _t(context, '概要', 'Overview'),
                            _t(context, '初回CI', 'First CI'),
                            _t(context, 'フォロー', 'Follow-up'),
                            _t(context, '実行履歴', 'Runs'),
                          ])
                            Tab(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                      Expanded(
                        child: TabBarView(
                          controller: tabs,
                          children: [
                            _Overview(
                              data: data,
                              history: history,
                              detail: detail,
                              first: () => tabs.animateTo(1),
                              follow: () => tabs.animateTo(2),
                              usage: () => _push<void>(
                                context,
                                _UsagePage(
                                  data: data,
                                  client: client,
                                  onChanged: reload,
                                ),
                              ),
                              onRefresh: reload,
                            ),
                            _FirstCi(data: data, contact: contact),
                            _Follow(
                              data: data,
                              detail: detail,
                              contact: contact,
                            ),
                            _History(
                              data: data,
                              detail: detail,
                              filter: filter,
                              onRefresh: reload,
                            ),
                          ],
                        ),
                      ),
                    ] else
                      Expanded(
                        child: Center(
                          child: snapshot.hasError
                              ? Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _t(
                                        context,
                                        '管理情報を取得できませんでした',
                                        'Admin data unavailable',
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: reload,
                                      child: Text(context.t.common.retry),
                                    ),
                                  ],
                                )
                              : const CircularProgressIndicator(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 64,
    child: Row(
      children: [
        const SizedBox(width: 8),
        const BackButton(),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
        ),
        ?action,
        const SizedBox(width: 12),
      ],
    ),
  );
}

class _Page extends StatelessWidget {
  const _Page({
    required this.title,
    required this.child,
    this.bottom,
    this.action,
  });
  final String title;
  final Widget child;
  final Widget? bottom, action;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(title: title, action: action),
              Expanded(child: child),
              if (bottom != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: bottom,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Scope extends StatelessWidget {
  const _Scope(this.period, {this.teamsOnly = false});
  final String period;
  final bool teamsOnly;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: SizedBox(
      height: 54,
      child: Row(
        children: [
          const Icon(Icons.groups_outlined, color: _purple, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              teamsOnly
                  ? _t(context, '全チーム', 'All teams')
                  : _t(context, '全チーム・全リポジトリ', 'All teams and repositories'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Text(period, style: _small),
        ],
      ),
    ),
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.name, {this.radius = 20});
  final String name;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final scheme = switch (name.characters.firstOrNull?.toUpperCase()) {
      'M' || 'T' => (0xffd9e2ff, 0xff284777),
      'A' || 'K' => (0xffbceee4, 0xff005349),
      'R' || 'N' => (0xffffdfd1, 0xff753e24),
      _ => (0xffeaddff, 0xff4f378b),
    };
    return CircleAvatar(
      radius: radius,
      backgroundColor: Color(scheme.$1),
      foregroundColor: Color(scheme.$2),
      child: Text(
        name.characters.firstOrNull?.toUpperCase() ?? '–',
        style: TextStyle(fontSize: radius * .8, fontWeight: FontWeight.w500),
      ),
    );
  }
}
