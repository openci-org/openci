part of 'admin_dashboard.dart';

String _yen(num amount) => '${NumberFormat('#,##0.#', 'ja').format(amount)}円';

String _count(BuildContext context, int n) => _t(context, '$n件', '$n');
String _period(BuildContext context) => _t(context, '直近24時間', 'Last 24 hours');

class _Overview extends StatelessWidget {
  const _Overview({
    required this.data,
    required this.history,
    required this.detail,
    required this.first,
    required this.follow,
    required this.usage,
    required this.onRefresh,
  });
  final AdminData data;
  final ValueChanged<int> history;
  final ValueChanged<AdminRun> detail;
  final VoidCallback first, follow, usage;
  final RefreshCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final runs = data.runs;
    final passed = runs.where((r) => r.success).length;
    final pending = data.users.where((u) => u.stage != 'complete').length;
    final attention = data.follow
        .where((i) => !i.recovered && !i.contacted)
        .take(2);
    final stages = <(String, int?), List<AdminRun>>{};
    for (final r in runs.where((r) => !r.success)) {
      (stages[(r.workflow, r.step)] ??= []).add(r);
    }
    final failures = stages.values.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final amount = data.usage.fold<num>(0, (total, t) => total + t.amount);
    Widget metric(
      String name,
      int value,
      int filter,
      Color color,
      IconData icon,
    ) => Expanded(
      child: InkWell(
        onTap: () => history(filter),
        child: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 8),
              Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
              Text('$value', style: Theme.of(context).textTheme.titleLarge),
              Text(_t(context, ' 件', ''), style: _caption),
              const SizedBox(width: 6),
              _arrow,
            ],
          ),
        ),
      ),
    );
    Widget link(
      IconData icon,
      String title,
      String caption,
      String value,
      VoidCallback onTap,
    ) => InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: const Color(0xffefe9ff),
              foregroundColor: _purple,
              child: Icon(icon, size: 20),
            ),
            _gap,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: _title),
                  const SizedBox(height: 4),
                  Text(caption, style: _caption),
                ],
              ),
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.32,
              ),
              child: Text(
                value,
                style: const TextStyle(
                  color: _purple,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            _gap,
            _arrow,
          ],
        ),
      ),
    );
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          _Scope(_period(context)),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: _soft,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: LayoutBuilder(
              builder: (context, box) {
                final diameter = math.min(116.0, box.maxWidth * .365);
                return SizedBox(
                  height: 116,
                  child: Row(
                    children: [
                      InkWell(
                        onTap: () => history(0),
                        customBorder: const CircleBorder(),
                        child: SizedBox.square(
                          dimension: diameter,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 10,
                                    value: runs.isEmpty
                                        ? 0
                                        : passed / runs.length,
                                    color: const Color(0xff218767),
                                    backgroundColor: runs.isEmpty
                                        ? const Color(0xffe5dff0)
                                        : const Color(0xffcb4941),
                                  ),
                                ),
                              ),
                              FittedBox(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _t(context, '実行数', 'Runs'),
                                      style: _small,
                                    ),
                                    Text(
                                      '${runs.length}',
                                      style: const TextStyle(
                                        fontSize: 30,
                                        height: 1.15,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(width: box.maxWidth * .09),
                      Expanded(
                        child: Material(
                          color: Colors.transparent,
                          child: Column(
                            children: [
                              metric(
                                _t(context, '成功', 'Passed'),
                                passed,
                                2,
                                _green,
                                Icons.check_circle_outline,
                              ),
                              const Divider(),
                              metric(
                                _t(context, '失敗', 'Failed'),
                                runs.length - passed,
                                1,
                                _red,
                                Icons.error_outline,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          link(
            Icons.account_tree_outlined,
            _t(context, '登録から初回CIまで', 'First CI'),
            _t(
              context,
              '直近7日間の登録者 ${data.users.length}人',
              '${data.users.length} signups in 7 days',
            ),
            _t(context, '未実行 $pending人', '$pending pending'),
            first,
          ),
          link(
            Icons.credit_card_outlined,
            _t(context, 'チーム別の利用状況', 'Team usage'),
            _t(context, '今月の未請求額', 'Unbilled this month'),
            _yen(amount),
            usage,
          ),
          _Heading(
            _t(context, '実行失敗・未連絡', 'Failures to follow up'),
            trailing: TextButton(
              onPressed: follow,
              child: Text(_t(context, 'フォロー一覧', 'Follow-up')),
            ),
          ),
          if (attention.isEmpty)
            _Empty(_t(context, '未連絡の失敗はありません', 'No outstanding failures')),
          for (final item in attention) _FollowRow(item, detail, compact: true),
          const Divider(),
          _Heading(
            _t(context, '工程別の失敗', 'Failures by step'),
            trailing: Text(
              _t(context, '再実行を含む', 'Includes retries'),
              style: _small,
            ),
          ),
          if (failures.isEmpty) _Empty(_t(context, '失敗はありません', 'No failures')),
          for (final group in failures)
            InkWell(
              onTap: () => detail(group.first),
              child: SizedBox(
                height: 48,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 5,
                        child: Text(
                          _stage(context, group.first),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 4,
                        child: LinearProgressIndicator(
                          value: group.length / failures.first.length,
                          backgroundColor: Colors.transparent,
                          color: const Color(0xff7d62c5),
                          minHeight: 10,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      SizedBox(
                        width: 58,
                        child: Text(
                          _count(context, group.length),
                          textAlign: TextAlign.end,
                          style: _title,
                        ),
                      ),
                      const SizedBox(width: 10),
                      _arrow,
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 56),
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Row(
      children: [
        Expanded(child: Text(text, style: _title)),
        ?trailing,
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
    child: Text(message, style: _caption, textAlign: TextAlign.center),
  );
}
