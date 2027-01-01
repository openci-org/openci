part of 'admin_dashboard.dart';

class _Notifications extends HookWidget {
  const _Notifications({required this.client, required this.data});

  final SupabaseClient client;
  final AdminData data;

  @override
  Widget build(BuildContext context) {
    final preferences = useState(data.preferences);
    final saving = useState(false);
    final changed = useState(false);
    String t(String ja, String en) => _t(context, ja, en);

    Future<void> save(String key, bool enabled) async {
      if (saving.value) return;
      final previous = preferences.value;
      final values = {...previous, key: enabled};
      saving.value = true;
      preferences.value = values;
      try {
        await client.rpc<void>(
          'admin_set_notifications',
          params: {
            'p_first_ci': values['firstCi'],
            'p_streak': values['streak'],
            'p_every': values['every'],
            'p_recovered': values['recovered'],
          },
        );
        if (context.mounted) changed.value = true;
      } catch (_) {
        if (!context.mounted) return;
        preferences.value = previous;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('通知設定を保存できませんでした', 'Could not save alert settings'),
            ),
          ),
        );
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Widget heading(String label) => Container(
      constraints: const BoxConstraints(minHeight: 40),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Text(
        label,
        style: const TextStyle(
          color: _purple,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
    );

    Widget setting(String key, double height, String title, String subtitle) =>
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: Center(
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              title: Text(title, style: _title),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(subtitle, style: _caption),
              ),
              value: preferences.value[key]!,
              activeTrackColor: _purple,
              onChanged: saving.value ? null : (value) => save(key, value),
            ),
          ),
        );

    const divider = Divider(height: 1);
    return PopScope<bool>(
      canPop: !saving.value && !changed.value,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !saving.value) Navigator.of(context).pop(changed.value);
      },
      child: _Page(
        title: t('運営の通知', 'Admin alerts'),
        child: ListView(
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: _Scope(''),
            ),
            divider,
            heading(t('初回CIの通知', 'First CI alerts')),
            setting(
              'firstCi',
              110,
              t('登録完了から24時間たっても未実行', 'No CI 24 hours after signup'),
              t('対象ユーザー1人につき1回、運営管理者だけに通知します。', 'Alert admins once per user.'),
            ),
            divider,
            heading(t('失敗の通知', 'Failure alerts')),
            setting(
              'streak',
              104,
              t('失敗が続いたとき', 'Repeated failures'),
              t(
                '同じフローの同じ工程で2回続けて失敗したときに通知します。',
                'Alert me after two consecutive failures at the same step in a flow.',
              ),
            ),
            const Divider(height: 1, indent: 16),
            setting(
              'every',
              84,
              t('失敗するたびに通知', 'Every failure'),
              t('1回目の失敗から通知します。', 'Include the first failure.'),
            ),
            divider,
            heading(t('フォロー後の通知', 'Follow-up alerts')),
            setting(
              'recovered',
              112,
              t('再実行で成功したとき', 'Successful retry'),
              t(
                '連絡済みのフローが再実行で成功したときに通知します。',
                'Alert me when a flow succeeds after follow-up.',
              ),
            ),
            divider,
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 96),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 20, 16),
                child: Row(
                  children: [
                    const Icon(Icons.lock_outline, size: 20, color: _muted),
                    _gap,
                    Expanded(
                      child: Text(
                        t(
                          '通知はアプリ内のベルから確認できます。ロック画面には表示されません。',
                          'Open the bell in the app to check alerts. They won’t appear on the lock screen.',
                        ),
                        style: _caption,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Load only on demand. The team screen never prefetches data about other
// teams and the only local state is a per-account read timestamp.
class _AdminBell extends HookWidget {
  const _AdminBell({required this.client});
  final SupabaseClient client;

  @override
  Widget build(BuildContext context) {
    final loading = useState(false);
    String t(String ja, String en) => _t(context, ja, en);

    Future<void> open() async {
      final account = client.auth.currentUser?.id;
      if (loading.value || account == null) return;
      loading.value = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        final key = 'genuineci.adminAlerts.${client.rest.url}.$account';
        final lastRead = prefs.getInt(key) ?? 0;
        final data = AdminData.fromJson(
          await client.rpc<Map<String, dynamic>>('admin_dashboard'),
        );
        if (!context.mounted || client.auth.currentUser?.id != account) return;
        final alerts = _adminAlerts(data);
        final unread = alerts
            .where((a) => a.at.millisecondsSinceEpoch > lastRead)
            .length;
        final labels = {
          'firstCi': t('登録完了から24時間たっても未実行', 'No CI 24 hours after signup'),
          'streak': t('同じ工程で2回連続失敗', 'Two consecutive failures'),
          'every': t('実行失敗', 'Failed run'),
          'recovered': t('フォロー後の再実行に成功', 'Successful retry after follow-up'),
        };
        loading.value = false;
        await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Row(
              children: [
                Expanded(child: Text(t('運営の通知', 'Admin alerts'))),
                if (unread > 0)
                  Badge.count(count: unread, backgroundColor: _red),
              ],
            ),
            content: alerts.isEmpty
                ? Text(t('通知はありません', 'No alerts'))
                : SizedBox(
                    width: 360,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: alerts.length,
                      itemBuilder: (_, i) {
                        final alert = alerts[i];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(labels[alert.kind]!),
                          subtitle: Text(
                            '${alert.label}\n${DateFormat('MM/dd HH:mm').format(alert.at.toLocal())}',
                          ),
                          trailing: alert.at.millisecondsSinceEpoch > lastRead
                              ? const Badge(backgroundColor: _red)
                              : null,
                        );
                      },
                    ),
                  ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(),
                child: Text(context.t.common.close),
              ),
            ],
          ),
        );
        if (alerts.isNotEmpty && client.auth.currentUser?.id == account) {
          await prefs.setInt(
            key,
            math.max(lastRead, alerts.first.at.millisecondsSinceEpoch),
          );
        }
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(t('通知を取得できませんでした', 'Could not load alerts')),
            ),
          );
        }
      } finally {
        if (context.mounted) loading.value = false;
      }
    }

    return IconButton(
      tooltip: t('運営の通知', 'Admin alerts'),
      onPressed: loading.value ? null : open,
      icon: loading.value
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.notifications_none),
    );
  }
}

typedef _AdminAlert = ({String kind, DateTime at, String label});

List<_AdminAlert> _adminAlerts(AdminData data) {
  final alerts = <_AdminAlert>[];
  final settings = data.preferences;
  if (settings['firstCi'] == true) {
    for (final user in data.users) {
      final at = user.registeredAt.add(const Duration(hours: 24));
      if (user.stage != 'complete' &&
          !user.contacted &&
          !at.isAfter(data.now)) {
        alerts.add((kind: 'firstCi', at: at, label: user.name));
      }
    }
  }
  for (final history in data.histories.values) {
    var failures = 0;
    int? step;
    var contacted = false;
    for (final run in history.reversed) {
      String? kind;
      if (run.success) {
        if (contacted && settings['recovered'] == true) kind = 'recovered';
        failures = 0;
        contacted = false;
      } else {
        if (step != run.step || run.step == null) {
          failures = 0;
          contacted = false;
        }
        step = run.step;
        failures++;
        contacted = contacted || run.contacted;
        if (failures == 2 && settings['streak'] == true) {
          kind = 'streak';
        } else if (settings['every'] == true) {
          kind = 'every';
        }
      }
      if (kind != null) {
        alerts.add((
          kind: kind,
          at: run.time,
          label: [
            run.team,
            run.repository,
            run.label,
          ].where((s) => s.trim().isNotEmpty).join(' · '),
        ));
      }
    }
  }
  return alerts..sort((a, b) => b.at.compareTo(a.at));
}
