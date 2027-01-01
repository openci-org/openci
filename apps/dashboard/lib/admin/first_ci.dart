part of 'admin_dashboard.dart';

String _people(BuildContext context, int count) =>
    _t(context, '$count人', '$count');

String _ago(BuildContext context, DateTime now, DateTime time) {
  final elapsed = now.difference(time);
  if (elapsed.inHours >= 72) {
    return _t(context, '${elapsed.inDays}日前', '${elapsed.inDays}d ago');
  }
  if (elapsed.inHours > 0) {
    return _t(context, '${elapsed.inHours}時間前', '${elapsed.inHours}h ago');
  }
  if (elapsed.inMinutes > 0) {
    return _t(context, '${elapsed.inMinutes}分前', '${elapsed.inMinutes}m ago');
  }
  return _t(context, 'たった今', 'Just now');
}

String _nextStep(BuildContext context, String stage) => switch (stage) {
  'github' => _t(context, 'GitHub連携', 'Connect GitHub'),
  'repository' => _t(context, 'リポジトリ選択', 'Select repository'),
  'purpose' => _t(context, '目的の選択', 'Choose a goal'),
  'workflow' => _t(context, 'フローの設定', 'Set up workflow'),
  'waiting' => _t(context, '初回CIの開始待ち', 'Awaiting first CI'),
  _ => _t(context, '初回CI', 'First CI'),
};

String _progress(BuildContext context, String stage) => switch (stage) {
  'github' => _t(context, 'GitHub連携が未完了', 'GitHub connection incomplete'),
  'repository' => _t(context, 'リポジトリが未選択', 'No repository selected'),
  'purpose' => _t(context, '目的が未選択', 'Goal not selected'),
  'workflow' => _t(context, 'CIが未設定', 'CI not configured'),
  _ => _t(context, '初回CIが未実行', 'No CI runs yet'),
};

bool _stale(AdminUser user, DateTime now) =>
    now.difference(user.progressAt).inHours >= 24;

class _FirstCi extends HookWidget {
  const _FirstCi({required this.data, required this.contact});

  final AdminData data;
  final _Contact contact;

  @override
  Widget build(BuildContext context) {
    final stale = useState(false);
    final theme = Theme.of(context);
    final users = data.users.where((u) => u.stage != 'complete').toList();
    final inactive = users.where((u) => _stale(u, data.now)).toList();
    final total = data.users.length;
    final done = total - users.length;
    final counts = {
      for (final stage in [
        'github',
        'repository',
        'purpose',
        'workflow',
        'waiting',
      ])
        stage: users.where((u) => u.stage == stage).length,
    };
    final maxCount = counts.values.fold(1, math.max);

    void openList([String? stage]) => unawaited(
      _push<void>(
        context,
        _PendingUsers(
          data: data,
          contact: contact,
          staleOnly: stale.value,
          stage: stage,
        ),
      ),
    );

    return ListView(
      children: [
        _Scope(
          _t(context, '直近7日間の登録者', 'Signups in the last 7 days'),
          teamsOnly: true,
        ),
        _SignupSummary(
          title: _t(context, '初回CIの実行率', 'First CI rate'),
          value: total == 0 ? '—' : '${(done * 100 / total).round()}%',
          completed: done,
          total: total,
          left: _t(
            context,
            '登録者$total人のうち$done人が実行',
            '$done of $total ran CI',
          ),
          right: _t(context, '未実行 ${users.length}人', '${users.length} pending'),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _t(context, '未実行のユーザー', 'Pending users'),
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TextButton(
                onPressed: users.isEmpty ? null : () => openList(),
                child: Text(_t(context, '一覧を見る', 'View list')),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            children: [
              for (final filter in [false, true])
                FilterChip(
                  label: Text(
                    filter
                        ? _t(
                            context,
                            '24時間以上進展なし  ${inactive.length}',
                            'No progress in 24h  ${inactive.length}',
                          )
                        : _t(
                            context,
                            'すべて  ${users.length}',
                            'All  ${users.length}',
                          ),
                  ),
                  selected: stale.value == filter,
                  onSelected: (_) => stale.value = filter,
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 44, 6),
          child: DefaultTextStyle(
            style: theme.textTheme.labelMedium!.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 13,
            ),
            child: Row(
              children: [
                Expanded(child: Text(_t(context, '次のステップ', 'Next step'))),
                Text(_t(context, '人数', 'Users')),
              ],
            ),
          ),
        ),
        for (final entry in counts.entries)
          _StageBar(
            label: _nextStep(context, entry.key),
            count: stale.value
                ? inactive.where((u) => u.stage == entry.key).length
                : entry.value,
            maxCount: maxCount,
            onTap: () => openList(entry.key),
          ),
        const Divider(height: 1),
        ListTile(
          minTileHeight: 98,
          contentPadding: const EdgeInsets.only(left: 16, right: 12),
          leading: Icon(
            Icons.mail_outline,
            color: theme.colorScheme.primary,
            size: 24,
          ),
          title: Text(
            _t(context, 'メール認証待ち', 'Awaiting verification'),
            style: theme.textTheme.titleMedium,
          ),
          subtitle: Text(
            _t(
              context,
              '直近7日間に登録を開始・未登録',
              'Signups started in the last 7 days',
            ),
            style: theme.textTheme.bodySmall,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _people(context, data.unverified),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
          onTap: () => _push<void>(context, _Unverified(data)),
        ),
      ],
    );
  }
}

class _StageBar extends StatelessWidget {
  const _StageBar({
    required this.label,
    required this.count,
    required this.maxCount,
    required this.onTap,
  });
  final String label;
  final int count;
  final int maxCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: count == 0 ? null : onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.only(left: 16, right: 12),
        child: Row(
          children: [
            Expanded(
              flex: 9,
              child: Text(label, style: theme.textTheme.bodyMedium),
            ),
            Expanded(
              flex: 8,
              child: LinearProgressIndicator(
                value: count / maxCount,
                minHeight: 10,
                borderRadius: BorderRadius.circular(6),
                stopIndicatorRadius: 0,
                trackGap: 0,
                color: count == maxCount
                    ? theme.colorScheme.primary
                    : const Color(0xff947ec9),
                backgroundColor: theme.colorScheme.surfaceContainer,
              ),
            ),
            Container(
              constraints: const BoxConstraints(minWidth: 54),
              alignment: Alignment.centerRight,
              child: Text(
                _people(context, count),
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: 8),
            if (count > 0)
              const Icon(Icons.chevron_right, size: 20)
            else
              const SizedBox(width: 20),
          ],
        ),
      ),
    );
  }
}

class _SignupSummary extends StatelessWidget {
  const _SignupSummary({
    required this.title,
    required this.value,
    required this.completed,
    required this.total,
    required this.left,
    required this.right,
  });

  final String title, value, left, right;
  final int completed, total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 18),
      decoration: BoxDecoration(
        color: const Color(0xfff7f4fc),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
              Text(
                value,
                style: theme.textTheme.headlineSmall!.copyWith(
                  color: colors.primary,
                  fontSize: 26,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              for (final filled in [true, false])
                if (filled ? completed > 0 : completed < total || total == 0)
                  Expanded(
                    flex: filled ? completed : math.max(1, total - completed),
                    child: Container(
                      margin: EdgeInsets.only(
                        right: filled && completed < total ? 3 : 0,
                      ),
                      height: 10,
                      decoration: BoxDecoration(
                        color: filled
                            ? colors.primary
                            : const Color(0xffcec2e7),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
            ],
          ),
          const SizedBox(height: 9),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 38),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    left,
                    style: theme.textTheme.bodyMedium!.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  right,
                  style: theme.textTheme.labelLarge!.copyWith(
                    color: colors.primary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PendingUsers extends HookWidget {
  const _PendingUsers({
    required this.data,
    required this.contact,
    this.stage,
    this.staleOnly = false,
  });

  final AdminData data;
  final _Contact contact;
  final String? stage;
  final bool staleOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filtered = useState(stage != null || staleOnly);
    final updated = useState(<String>{});
    final users =
        data.users
            .where(
              (u) =>
                  u.stage != 'complete' &&
                  (!filtered.value ||
                      ((stage == null || u.stage == stage) &&
                          (!staleOnly || _stale(u, data.now)))),
            )
            .toList()
          ..sort((a, b) => a.progressAt.compareTo(b.progressAt));
    final filter = [
      if (filtered.value && staleOnly)
        _t(context, '24時間以上進展なし', 'No progress in 24h'),
      if (filtered.value && stage != null) _nextStep(context, stage!),
      if (!filtered.value) _t(context, '全ステップ', 'All steps'),
      _people(context, users.length),
    ].join(' ・ ');
    return _Page(
      title: _t(context, '未実行のユーザー', 'Pending users'),
      action: filtered.value
          ? TextButton(
              onPressed: () => filtered.value = false,
              child: Text(_t(context, '全員を表示', 'Show all')),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(filter, style: theme.textTheme.titleMedium),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.separated(
              itemCount: users.length,
              separatorBuilder: (_, _) => const Divider(height: 1, indent: 68),
              itemBuilder: (context, index) {
                final user = users[index];
                final contacted =
                    user.contacted || updated.value.contains(user.id);
                return ListTile(
                  minTileHeight: 89,
                  contentPadding: const EdgeInsets.only(left: 16, right: 12),
                  horizontalTitleGap: 12,
                  leading: _Avatar(user.name),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text.rich(
                          TextSpan(
                            text: user.name,
                            children: [
                              TextSpan(
                                text: '  ${user.team}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        _ago(context, data.now, user.progressAt),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _nextStep(context, user.stage),
                        style: theme.textTheme.labelLarge!.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      Text(
                        contacted
                            ? _t(context, '連絡済み', 'Contacted')
                            : _progress(context, user.stage),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                  onTap: () => _push<void>(
                    context,
                    _UserProgress(
                      user: user,
                      now: data.now,
                      contacted: contacted,
                      contact: contact,
                      onContacted: () =>
                          updated.value = {...updated.value, user.id},
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _UserProgress extends HookWidget {
  const _UserProgress({
    required this.user,
    required this.now,
    required this.contacted,
    required this.contact,
    required this.onContacted,
  });
  final AdminUser user;
  final DateTime now;
  final bool contacted;
  final _Contact contact;
  final VoidCallback onContacted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sent = useState(contacted);
    final ago = _ago(context, now, user.progressAt);
    return _Page(
      title: _t(context, '初回CIまでの進捗', 'First CI progress'),
      bottom: FilledButton.icon(
        onPressed: sent.value
            ? () => Navigator.pop(context)
            : () async {
                final ok = await contact(
                  context,
                  name: user.name,
                  email: user.email,
                  team: user.team,
                  userId: user.id,
                );
                if (context.mounted && ok) {
                  sent.value = true;
                  onContacted();
                }
              },
        icon: Icon(sent.value ? Icons.arrow_back : Icons.mail_outline),
        label: Text(
          sent.value
              ? _t(context, 'ユーザー一覧に戻る', 'Back to users')
              : _t(context, 'サポートメールを作成', 'Write support email'),
        ),
      ),
      child: ListView(
        children: [
          ListTile(
            minTileHeight: 88,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: _Avatar(user.name, radius: 23),
            title: Text(
              user.name,
              style: theme.textTheme.titleLarge!.copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: user.team.isEmpty ? null : Text(user.team),
            trailing: Text(
              sent.value
                  ? _t(context, '連絡済み', 'Contacted')
                  : _t(context, '未連絡', 'Not contacted'),
              style: theme.textTheme.labelLarge!.copyWith(
                color: colors.primary,
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t(context, '次のステップ', 'Next step'),
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  _nextStep(context, user.stage),
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.schedule, size: 18),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        _t(context, '最終操作は$ago', 'Last activity $ago'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _progress(context, user.stage),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _t(
                          context,
                          'メール認証と登録は完了しています。初回CIの実行はまだ記録されていません。',
                          'Registration is complete. No CI runs have been recorded yet.',
                        ),
                        style: theme.textTheme.bodyMedium!.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              _t(context, '直近の操作', 'Recent activity'),
              style: theme.textTheme.labelLarge!.copyWith(
                color: colors.primary,
              ),
            ),
          ),
          if (user.progressAt.isAfter(user.registeredAt)) ...[
            ListTile(
              title: Text(_t(context, '最終操作', 'Last activity')),
              trailing: Text(ago),
            ),
            const Divider(height: 1, indent: 20),
          ],
          ListTile(
            title: Text(
              _t(context, 'メール認証・登録完了', 'Email verified and registered'),
            ),
            trailing: Text(_ago(context, now, user.registeredAt)),
          ),
        ],
      ),
    );
  }
}

class _Unverified extends StatelessWidget {
  const _Unverified(this.data);
  final AdminData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = data.users.length + data.unverified;
    return _Page(
      title: _t(context, 'メール認証待ち', 'Awaiting verification'),
      child: ListView(
        children: [
          _Scope(
            _t(context, '直近7日間に登録を開始', 'Signups in the last 7 days'),
            teamsOnly: true,
          ),
          _SignupSummary(
            title: _t(context, '登録を開始', 'Signups started'),
            value: _people(context, total),
            completed: data.users.length,
            total: total,
            left: _t(
              context,
              '登録完了 ${data.users.length}人',
              '${data.users.length} registered',
            ),
            right: _t(
              context,
              '認証待ち ${data.unverified}人',
              '${data.unverified} pending',
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _t(context, '認証待ちの時間', 'Time awaiting verification'),
              style: theme.textTheme.labelLarge!.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          ListTile(
            leading: Icon(Icons.mail_outline, color: theme.colorScheme.primary),
            title: Text(_t(context, '24時間未満', 'Less than 24 hours')),
            trailing: Text(
              _people(context, data.unverified - data.unverifiedStale),
            ),
          ),
          const Divider(height: 1, indent: 52),
          ListTile(
            leading: Icon(Icons.schedule, color: theme.colorScheme.primary),
            title: Text(_t(context, '24時間以上', '24 hours or longer')),
            trailing: Text(_people(context, data.unverifiedStale)),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.lock_outline, size: 20),
            title: Text(
              _t(
                context,
                'メール認証が完了するまで、連絡先は表示されません。',
                'Contact details are hidden until email verification is complete.',
              ),
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
