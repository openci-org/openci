part of 'admin_dashboard.dart';

String _monthLabel(BuildContext context, DateTime when) => _t(
  context,
  '${when.year}年${when.month}月',
  DateFormat('MMMM yyyy', 'en_US').format(when),
);

String _minutes(BuildContext context, num value) {
  final minutes = NumberFormat('#,##0.##', 'en_US').format(value);
  return _t(context, '$minutes分', '$minutes min');
}

Widget _usageSubtitle(BuildContext context, num macos, num linux) => Wrap(
  spacing: 12,
  children: [
    Text('macOS ${_minutes(context, macos)}', style: _small),
    Text('Linux ${_minutes(context, linux)}', style: _small),
  ],
);

const _apple = Icon(Icons.apple, size: 16, color: Color(0xff503b8b));
const _terminal = Icon(Icons.terminal, size: 16, color: Color(0xff81334b));
const _balanceStyle = TextStyle(
  fontSize: 32,
  fontWeight: FontWeight.w500,
  color: Color(0xff503b8b),
);
const _summaryBox = BoxDecoration(
  color: _soft,
  borderRadius: BorderRadius.all(Radius.circular(20)),
);

class _UsagePage extends HookWidget {
  const _UsagePage({
    required this.data,
    required this.client,
    required this.onChanged,
  });

  final AdminData data;
  final SupabaseClient client;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final snapshot = useState(data);
    final teams = snapshot.value.usage;
    final now = snapshot.value.japan;

    Future<void> reset(TeamUsage team) async {
      await client.rpc(
        'admin_reset_usage',
        params: {
          'p_team_id': team.id,
          'p_month': DateFormat('yyyy-MM-01', 'en_US').format(now),
          'p_linux': team.linux,
          'p_macos': team.macos,
          'p_credit': team.credit,
        },
      );
      if (!context.mounted) return;
      await onChanged();
      final updated = AdminData.fromJson(
        await client.rpc<Map<String, dynamic>>('admin_dashboard'),
      );
      if (context.mounted) snapshot.value = updated;
    }

    Widget platform(Icon icon, String os, int minutes) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 8),
        Text(os, style: _small),
        const SizedBox(width: 6),
        Text(_minutes(context, minutes), style: _title),
      ],
    );
    return _Page(
      title: _t(context, 'チーム別の利用状況', 'Team usage'),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(child: Text(_monthLabel(context, now), style: _title)),
                Text(
                  _t(
                    context,
                    '${now.month}月${now.day}日時点',
                    'As of ${DateFormat('MMM d', 'en_US').format(now)}',
                  ),
                  style: _small,
                ),
              ],
            ),
          ),
          Container(
            decoration: _summaryBox,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t(context, '全チームの未請求額', 'Unbilled total'),
                  style: const TextStyle(
                    color: _purple,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  _yen(teams.fold<num>(0, (total, t) => total + t.amount)),
                  style: _balanceStyle,
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 36,
                  runSpacing: 8,
                  children: [
                    platform(
                      _apple,
                      'macOS',
                      teams.fold<int>(0, (total, t) => total + t.macos),
                    ),
                    platform(
                      _terminal,
                      'Linux',
                      teams.fold<int>(0, (total, t) => total + t.linux),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 24, 32, 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _t(context, '${teams.length}チーム', '${teams.length} teams'),
                    style: _title,
                  ),
                ),
                Text(_t(context, '未請求額', 'Unbilled'), style: _small),
              ],
            ),
          ),
          for (final team in teams) ...[
            ListTile(
              minTileHeight: 88,
              contentPadding: EdgeInsets.zero,
              horizontalTitleGap: 12,
              leading: const CircleAvatar(
                backgroundColor: Color(0xffefe9ff),
                child: Icon(Icons.groups_outlined, color: _purple, size: 22),
              ),
              title: Text(team.name, style: _title),
              subtitle: _usageSubtitle(context, team.macos, team.linux),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_yen(team.amount), style: _title),
                  _gap,
                  _arrow,
                ],
              ),
              onTap: () => _push<void>(
                context,
                ValueListenableBuilder<AdminData>(
                  valueListenable: snapshot,
                  builder: (context, view, _) {
                    final current = view.usage
                        .where((t) => t.id == team.id)
                        .firstOrNull;
                    if (current == null) {
                      return _Page(
                        title: team.name,
                        child: Center(
                          child: Text(
                            _t(context, '今月の利用はありません', 'No usage this month'),
                          ),
                        ),
                      );
                    }
                    return _TeamDetails(
                      team: current,
                      now: view.japan,
                      reset: () => reset(current),
                    );
                  },
                ),
              ),
            ),
            if (team != teams.last) const Divider(height: 1, indent: 52),
          ],
        ],
      ),
    );
  }
}

class _TeamDetails extends HookWidget {
  const _TeamDetails({required this.team, required this.now, this.reset});

  final TeamUsage team;
  final DateTime now;
  final Future<void> Function()? reset;

  @override
  Widget build(BuildContext context) {
    final byRepo = useState(false);
    final saving = useState(false);
    final history = reset == null;
    final repoCount = team.breakdown
        .map((line) => line.repository)
        .where((r) => r.isNotEmpty)
        .toSet()
        .length;
    final range = _t(
      context,
      '${now.year}年${now.month}月1日〜${now.day}日',
      '${DateFormat('MMM', 'en_US').format(now)} 1–${now.day}, ${now.year}',
    );
    final credit = team.amount.floor();
    Future<void> confirm() async {
      final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(
            _t(context, '今月分をリセットしますか？', 'Reset this month’s balance?'),
          ),
          content: Text(
            [
              '${team.name}　${_monthLabel(context, now)}',
              '',
              'macOS　${_minutes(context, team.macos)}',
              'Linux　${_minutes(context, team.linux)}',
              '${_t(context, '未請求額', 'Unbilled')}　${_yen(team.amount)} → ${_yen(team.amount - credit)}',
              '',
              _t(
                context,
                '${_yen(credit)}を今月分から差し引きます。利用履歴と請求済みの金額は変わりません。以降の利用分は通常どおり加算されます。',
                'Apply a ${_yen(credit)} credit to this month. Usage history and past invoices will stay the same. Future usage will accrue as usual.',
              ),
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(_t(context, 'キャンセル', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(
                _t(context, 'リセットする', 'Reset'),
                style: const TextStyle(color: _red),
              ),
            ),
          ],
        ),
      );
      if (yes != true || !context.mounted) return;
      saving.value = true;
      try {
        await reset!();
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                _t(
                  context,
                  '反映を確認できませんでした。最新の利用状況を再読み込みしてください。',
                  'Could not verify the change. Refresh usage to check the balance.',
                ),
              ),
            ),
          );
        }
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Widget platform(Icon icon, String os, int minutes, num rate) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              os,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Expanded(
            flex: 5,
            child: Text(
              '${_minutes(context, minutes)} × ${_yen(rate)}',
              textAlign: TextAlign.end,
              style: _caption,
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              _yen(minutes * rate),
              textAlign: TextAlign.end,
              style: _title,
            ),
          ),
        ],
      ),
    );
    return _Page(
      title: history ? _t(context, '利用分の調整履歴', 'Credit history') : team.name,
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Row(
              children: [
                const Icon(Icons.groups_outlined, size: 20, color: _muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    history
                        ? team.name
                        : _t(
                            context,
                            '${team.members}人・$repoCountリポジトリ',
                            '${team.members} members · $repoCount repos',
                          ),
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
                Text(range, style: _small),
              ],
            ),
          ),
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            padding: const EdgeInsets.all(16),
            decoration: _summaryBox,
            child: Column(
              children: [
                if (history)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_t(context, '利用料', 'Usage')}  ${_yen(team.macos + team.linux / 10)}',
                          style: _title,
                        ),
                      ),
                      Text(
                        '${_t(context, '調整額', 'Credit')}  −${_yen(team.credit)}',
                        style: _title,
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _t(context, '${now.month}月の未請求額', 'Unbilled'),
                              style: const TextStyle(color: _purple),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _yen(team.amount),
                                style: _balanceStyle,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (credit > 0)
                        TextButton.icon(
                          onPressed: saving.value ? null : confirm,
                          icon: const Icon(Icons.restart_alt, size: 18),
                          label: Text(_t(context, '利用分をリセット', 'Reset balance')),
                        )
                      else if (team.credit > 0) ...[
                        const Icon(
                          Icons.check_circle_outline,
                          size: 18,
                          color: _green,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _t(context, 'リセット済み', 'Credited'),
                          style: const TextStyle(color: _green),
                        ),
                      ],
                    ],
                  ),
                const Divider(height: 20),
                platform(_apple, 'macOS', team.macos, 1),
                platform(_terminal, 'Linux', team.linux, 0.1),
                if (team.credit > 0 && !history)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _t(context, '調整額', 'Credit'),
                          style: _caption,
                        ),
                      ),
                      Text('−${_yen(team.credit)}', style: _title),
                    ],
                  ),
              ],
            ),
          ),
          if (history)
            for (final entry in team.credits)
              ListTile(
                leading: const Icon(Icons.history, color: _purple),
                title: Text(
                  DateFormat('yyyy-MM-dd HH:mm', 'en_US').format(entry.time),
                ),
                trailing: Text('−${_yen(entry.amount)}', style: _title),
              )
          else if (team.credit > 0)
            ListTile(
              leading: const Icon(Icons.history, color: _purple),
              title: Text(_t(context, '利用分の調整履歴', 'Credit history')),
              trailing: _arrow,
              onTap: () =>
                  _push<void>(context, _TeamDetails(team: team, now: now)),
            ),
          DefaultTabController(
            length: 2,
            child: TabBar(
              onTap: (index) => byRepo.value = index == 1,
              tabs: [
                Tab(text: _t(context, 'ユーザー別', 'By user')),
                Tab(text: _t(context, 'リポジトリ別', 'By repository')),
              ],
            ),
          ),
          _UsageBreakdown(team: team, byRepo: byRepo.value),
        ],
      ),
    );
  }
}

class _UsageBreakdown extends StatelessWidget {
  const _UsageBreakdown({required this.team, required this.byRepo});
  final TeamUsage team;
  final bool byRepo;

  @override
  Widget build(BuildContext context) {
    final groups = <String?, List<UsageLine>>{};
    for (final line in team.breakdown) {
      (groups[byRepo ? line.repository : line.name] ??= []).add(line);
    }

    Widget summary(
      String? name,
      List<UsageLine> lines, {
      required bool nested,
    }) {
      final repo = byRepo != nested;
      final title = name == null || name.isEmpty
          ? _t(context, '未割り当て', 'Unassigned')
          : name;
      final linux = lines.fold<num>(0, (sum, line) => sum + line.linux);
      final macos = lines.fold<num>(0, (sum, line) => sum + line.macos);
      final icon = Icon(
        repo ? Icons.folder_outlined : Icons.person_outline,
        size: nested ? 18 : 22,
        color: nested ? _muted : _purple,
      );
      return Row(
        children: [
          if (nested)
            icon
          else if (repo)
            CircleAvatar(backgroundColor: const Color(0xffefe9ff), child: icon)
          else
            _Avatar(title),
          _gap,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: nested
                      ? const TextStyle(fontWeight: FontWeight.w500)
                      : _title,
                ),
                const SizedBox(height: 4),
                _usageSubtitle(context, macos, linux),
              ],
            ),
          ),
          Text(_yen(macos + linux / 10), style: nested ? _caption : _title),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 44, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  byRepo
                      ? _t(
                          context,
                          '${groups.length}リポジトリ',
                          '${groups.length} repos',
                        )
                      : _t(
                          context,
                          '${team.members}人',
                          '${team.members} members',
                        ),
                  style: _caption,
                ),
              ),
              Text(_t(context, '利用料', 'Usage'), style: _small),
            ],
          ),
        ),
        for (final group in groups.entries) ...[
          ExpansionTile(
            key: ValueKey((byRepo, group.key)),
            initiallyExpanded: group.key == groups.keys.first,
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
            title: summary(group.key, group.value, nested: false),
            children: [
              for (final line in group.value)
                Padding(
                  padding: const EdgeInsets.fromLTRB(68, 12, 44, 12),
                  child: summary(byRepo ? line.name : line.repository, [
                    line,
                  ], nested: true),
                ),
            ],
          ),
          const Divider(height: 1, indent: 68),
        ],
        if (team.credit > 0 || team.breakdown.any((line) => line.name == null))
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _t(
                context,
                '内訳は分単位の切り上げ・調整前の実測値です。実行者を特定できない利用分は「未割り当て」と表示されます。',
                'Breakdown uses measured time before rounding and credits. Runs without a known user are unassigned.',
              ),
              style: _small,
            ),
          ),
      ],
    );
  }
}
