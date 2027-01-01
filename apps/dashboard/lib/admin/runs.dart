part of 'admin_dashboard.dart';

String _time(AdminRun run) => DateFormat('HH:mm').format(run.time);

String _stage(BuildContext context, AdminRun run) => run.step == null
    ? run.workflow
    : _t(
        context,
        '${run.workflow} 第${run.step}工程',
        '${run.workflow} · Step ${run.step}',
      );

String _status(BuildContext context, AdminRun run) => run.success
    ? _t(context, '成功', 'Passed')
    : run.status == 'timed_out'
    ? _t(context, 'タイムアウト', 'Timed out')
    : _t(context, '失敗', 'Failed');

String _result(BuildContext context, AdminIncident item) {
  if (item.recovered) {
    return item.failures.isEmpty
        ? _t(context, '成功', 'Passed')
        : (item.latest.attempt ?? 0) > 1
        ? _t(context, '再実行で成功', 'Passed on retry')
        : _t(context, '次の実行で成功', 'Next run passed');
  }
  final n = item.failures.length;
  return n == 1
      ? _status(context, item.latest)
      : _t(context, '$n回連続で失敗', '$n consecutive failures');
}

String _section(BuildContext context, AdminIncident item) => item.recovered
    ? _t(context, '解消済み', 'Resolved')
    : item.contacted
    ? _t(context, '連絡済み', 'Contacted')
    : _t(context, '未連絡', 'Not contacted');

class _History extends StatelessWidget {
  const _History({
    required this.data,
    required this.detail,
    required this.filter,
    required this.onRefresh,
  });
  final AdminData data;
  final ValueChanged<AdminRun> detail;
  final ValueNotifier<int> filter;
  final RefreshCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final groups = [
      data.runs,
      data.runs.where((r) => !r.success).toList(),
      data.runs.where((r) => r.success).toList(),
    ];
    final labels = [
      _t(context, 'すべて', 'All'),
      _t(context, '失敗', 'Failed'),
      _t(context, '成功', 'Passed'),
    ];
    final visible = groups[filter.value];
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: 2 + math.max(1, visible.length),
        itemBuilder: (context, index) {
          if (index == 0) return _Scope(_period(context));
          if (index == 1) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Wrap(
                spacing: 8,
                children: [
                  for (var i = 0; i < labels.length; i++)
                    FilterChip(
                      label: Text('${labels[i]}  ${groups[i].length}'),
                      selected: filter.value == i,
                      onSelected: (_) => filter.value = i,
                    ),
                ],
              ),
            );
          }
          if (visible.isEmpty) {
            return _Empty(
              _t(context, '該当する実行はありません', 'No runs match this filter'),
            );
          }
          final run = visible[index - 2];
          final color = run.success ? _green : _red;
          return Column(
            children: [
              InkWell(
                onTap: () => detail(run),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                  constraints: const BoxConstraints(minHeight: 89),
                  child: Row(
                    children: [
                      Icon(
                        run.success
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                        color: color,
                        size: 22,
                      ),
                      _gap,
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    run.repository,
                                    style: _title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(_time(run), style: _small),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Text(
                                  _status(context, run),
                                  style: TextStyle(
                                    color: color,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    run.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [?run.name, run.team].join(' ・ '),
                              style: _caption,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      _gap,
                      _arrow,
                    ],
                  ),
                ),
              ),
              const Divider(indent: 52),
            ],
          );
        },
      ),
    );
  }
}

class _FollowRow extends StatelessWidget {
  const _FollowRow(this.item, this.detail, {this.compact = false});
  final AdminIncident item;
  final ValueChanged<AdminRun> detail;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final r = item.latest;
    final color = item.recovered
        ? _green
        : item.contacted
        ? _muted
        : _red;
    final status = item.contacted && !item.recovered
        ? _section(context, item)
        : _result(context, item);
    return InkWell(
      onTap: () => detail(r),
      child: Container(
        constraints: BoxConstraints(minHeight: compact ? 76 : 102),
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(
          children: [
            _Avatar(r.owner),
            _gap,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: _title,
                            children: [
                              TextSpan(text: r.owner),
                              if (r.name != null)
                                TextSpan(
                                  text: '  ${r.team}',
                                  style: _caption.copyWith(
                                    fontWeight: FontWeight.normal,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(_time(r), style: _small),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (!compact) ...[
                        Icon(
                          item.recovered
                              ? Icons.check_circle_outline
                              : item.contacted
                              ? Icons.mail_outline
                              : Icons.error_outline,
                          color: color,
                          size: 16,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '${r.workflow}  ',
                                style: compact
                                    ? _caption
                                    : TextStyle(color: color),
                              ),
                              TextSpan(
                                text: status,
                                style: TextStyle(
                                  color: color,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (!compact) ...[
                    const SizedBox(height: 3),
                    Text(
                      r.repository,
                      style: _caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            _gap,
            _arrow,
          ],
        ),
      ),
    );
  }
}

class _Follow extends StatelessWidget {
  const _Follow({
    required this.data,
    required this.detail,
    required this.contact,
  });
  final AdminData data;
  final ValueChanged<AdminRun> detail;
  final _Contact contact;
  @override
  Widget build(BuildContext context) {
    final sections = [
      data.follow.where((i) => !i.recovered && !i.contacted),
      data.follow.where((i) => !i.recovered && i.contacted),
      data.follow.where((i) => i.recovered),
    ];
    return ListView(
      children: [
        _Scope(_period(context)),
        ListTile(
          minTileHeight: 72,
          leading: const CircleAvatar(
            backgroundColor: Color(0xffefe9ff),
            child: Icon(Icons.schedule, color: _purple),
          ),
          title: Text(
            _t(context, '初回CI前のフォロー', 'First CI follow-up'),
            style: _title,
          ),
          subtitle: Text(
            _t(
              context,
              '直近7日間の登録・24時間以上操作なし',
              'Registered this week, inactive for 24h',
            ),
            style: _small,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _people(context, data.stale),
                style: const TextStyle(color: _purple),
              ),
              _gap,
              _arrow,
            ],
          ),
          onTap: () => _push<void>(
            context,
            _PendingUsers(data: data, contact: contact, staleOnly: true),
          ),
        ),
        if (data.follow.isEmpty)
          _Empty(_t(context, 'フォロー対象はありません', 'No follow-up needed')),
        for (final items in sections)
          if (items.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                _section(context, items.first),
                style: const TextStyle(
                  color: _purple,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            for (final item in items) ...[
              _FollowRow(item, detail),
              Divider(indent: item == items.last ? 0 : 68),
            ],
          ],
      ],
    );
  }
}

class _RunDetail extends HookWidget {
  const _RunDetail({
    required this.incident,
    required this.contact,
    required this.onFollow,
  });
  final AdminIncident incident;
  final _Contact contact;
  final VoidCallback onFollow;
  @override
  Widget build(BuildContext context) {
    final run = incident.latest;
    String attemptLabel(AdminRun row) {
      final attempt = row.attempt;
      if (attempt == null || row.number != run.number) {
        return row.number == null ? row.workflow : '#${row.number}';
      }
      return attempt == 1
          ? _t(context, '初回実行', 'First run')
          : _t(context, '再実行 ${attempt - 1}回目', 'Retry ${attempt - 1}');
    }

    final contacted = useState(incident.contacted);
    final failed = incident.failures.firstOrNull;
    final color = run.success ? _green : _red;
    final status = contacted.value && !run.success
        ? _t(context, '連絡済み', 'Contacted')
        : _section(context, incident);
    final message = failed == null
        ? _t(context, 'すべての工程が正常に完了しました。', 'All steps completed successfully.')
        : [
            if (failed.exitCode != null)
              _t(
                context,
                '終了コード ${failed.exitCode}',
                'Exit code ${failed.exitCode}',
              ),
            if (failed.status == 'timed_out')
              _t(context, '制限時間を超えました。', 'Time limit exceeded.'),
            if (run.success)
              _t(context, 'その後の実行で正常に完了しました。', 'The next attempt succeeded.'),
            if (failed.step == null)
              _t(context, '失敗した工程の記録がありません。', 'No failed step was recorded.'),
            if (!run.success &&
                failed.exitCode == null &&
                failed.status != 'timed_out')
              _t(context, '実行が途中で停止しました。', 'Execution stopped early.'),
          ].join('  ');
    return _Page(
      title: _t(context, '実行の詳細', 'Run details'),
      bottom: run.success
          ? null
          : contacted.value
          ? FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                onFollow();
              },
              child: Text(_t(context, 'フォロー一覧へ', 'Follow-up list')),
            )
          : run.email == null
          ? Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                _t(context, '連絡先を特定できません', 'No verified individual contact'),
                style: _caption,
                textAlign: TextAlign.center,
              ),
            )
          : FilledButton.icon(
              onPressed: () async {
                final sent = await contact(
                  context,
                  name: run.owner,
                  email: run.email!,
                  team: run.team,
                  run: run,
                );
                if (context.mounted && sent) contacted.value = true;
              },
              icon: const Icon(Icons.mail_outline),
              label: Text(
                _t(context, '${run.owner} さんに連絡', 'Contact ${run.owner}'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
      child: ListView(
        children: [
          ListTile(
            minTileHeight: 88,
            leading: _Avatar(run.owner, radius: 23),
            title: Text(run.owner, style: _title),
            subtitle: run.name == null ? null : Text(run.team),
            trailing: failed == null
                ? null
                : Text(
                    status,
                    style: TextStyle(color: run.success ? _green : _purple),
                  ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.account_tree_outlined,
                      size: 20,
                      color: _muted,
                    ),
                    _gap,
                    Expanded(
                      child: Text(
                        run.repository,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (run.number != null)
                      Text('#${run.number}', style: _caption),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  run.workflow,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      run.success
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      color: color,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _result(context, incident),
                        style: _title.copyWith(color: color),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  decoration: BoxDecoration(
                    color: _soft,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_stage(context, failed ?? run), style: _title),
                      const SizedBox(height: 8),
                      Text(message, style: _caption),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              _t(context, '実行の経過', 'Run history'),
              style: const TextStyle(color: _purple),
            ),
          ),
          for (final (index, r) in incident.history.indexed) ...[
            ListTile(
              minTileHeight: 48,
              leading: Text(_time(r), style: _caption),
              title: Row(
                children: [
                  Icon(
                    r.success
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    size: 20,
                    color: r.success ? _green : _red,
                  ),
                  _gap,
                  Expanded(
                    child: Text(
                      attemptLabel(r),
                      style: _caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              trailing: Text(
                _status(context, r),
                style: TextStyle(color: r.success ? _green : _red),
              ),
            ),
            if (index + 1 < incident.history.length) const Divider(indent: 82),
          ],
        ],
      ),
    );
  }
}
