part of 'admin_dashboard.dart';

// Hand off only an editable draft to the operator's mail client. Launching a
// URL is not proof of delivery, so recording contact requires confirmation.
class _SupportPage extends HookWidget {
  const _SupportPage({
    required this.name,
    required this.email,
    required this.team,
    required this.run,
    required this.confirm,
  });
  final String name, email, team;
  final AdminRun? run;
  final Future<void> Function() confirm;

  @override
  Widget build(BuildContext context) {
    final source = run;
    final topic =
        source?.workflow ?? _t(context, '初回CIの設定', 'your first CI run');
    final cleanSubject = topic.replaceAll(RegExp(r'[\r\n]'), ' ');
    final subject = useTextEditingController(
      text: _t(context, '$cleanSubjectのお手伝いについて', 'Help with $cleanSubject'),
    );
    final greeting = _t(
      context,
      '$name さん、こんにちは。\nGenuineCI サポートです。',
      'Hi $name,\n\nThis is GenuineCI Support.',
    );
    final message = useTextEditingController(
      text:
          '$greeting\n\n${source == null ? _t(context, '初回CIの設定でお困りですか？ GitHubとの連携やワークフローの設定をお手伝いできます。', 'Would you like help connecting GitHub or configuring your first workflow?') : _t(context, '$topic の実行でお困りのことはありますか？ 設定を一緒に確認しましょうか？', 'Would you like help investigating the failed $topic run?')}',
    );
    final pending = useState(false);
    final opened = useState(false);
    final error = useState<String?>(null);

    Future<void> compose() async {
      final title = subject.text.trim();
      final body = message.text.trim();
      if (title.isEmpty ||
          body.isEmpty ||
          RegExp(r'[\r\n]').hasMatch(title) ||
          !RegExp(r'^[^\s,;?&#<>@]+@[^\s,;?&#<>@]+$').hasMatch(email)) {
        error.value = _t(
          context,
          '宛先、件名、本文を確認してください。',
          'Check the recipient, subject and message.',
        );
        return;
      }
      final uri = Uri(
        scheme: 'mailto',
        path: email,
        query:
            'subject=${Uri.encodeComponent(title)}&body=${Uri.encodeComponent(body)}',
      );
      pending.value = true;
      try {
        final launched = await launchUrl(uri, webOnlyWindowName: '_self');
        if (!context.mounted) return;
        if (!launched) throw StateError('no email handler');
        opened.value = true;
        error.value = null;
      } catch (_) {
        if (context.mounted) {
          error.value = _t(
            context,
            'メールアプリを開けませんでした。',
            'No mail app could be opened.',
          );
        }
      } finally {
        if (context.mounted) pending.value = false;
      }
    }

    Future<void> record() async {
      pending.value = true;
      try {
        await confirm();
        if (context.mounted) Navigator.pop(context, true);
      } catch (_) {
        if (context.mounted) {
          error.value = _t(
            context,
            '連絡済みに更新できませんでした。',
            'Could not save contact status.',
          );
        }
      } finally {
        if (context.mounted) pending.value = false;
      }
    }

    return _Page(
      title: _t(context, 'サポートメール', 'Support email'),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error.value != null)
            Text(error.value!, style: const TextStyle(color: _red)),
          if (opened.value)
            TextButton(
              onPressed: pending.value ? null : compose,
              child: Text(_t(context, '下書きを開き直す', 'Reopen draft')),
            ),
          FilledButton(
            onPressed: pending.value
                ? null
                : opened.value
                ? record
                : compose,
            child: Text(
              opened.value
                  ? _t(context, '送信したので連絡済みにする', 'I sent it · Mark contacted')
                  : _t(context, 'メールアプリで送信', 'Open in mail app'),
            ),
          ),
        ],
      ),
      child: ListView(
        children: [
          ListTile(
            minTileHeight: 84,
            leading: _Avatar(name, radius: 23),
            title: Text(
              _t(context, '$name さんの登録メールアドレス', 'Registered email for $name'),
              style: _title,
            ),
            subtitle: Text(team.isEmpty ? email : '$team ・ $email'),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t(context, '差出人   メールアプリで選択', 'From   Choose in mail app'),
                  style: _caption,
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: subject,
                  decoration: InputDecoration(
                    labelText: _t(context, '件名', 'Subject'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: message,
                  minLines: 10,
                  maxLines: null,
                  decoration: InputDecoration(
                    alignLabelWithHint: true,
                    labelText: _t(context, '本文', 'Message'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 32),
                Row(
                  children: [
                    const Icon(Icons.shield_outlined, color: _muted, size: 18),
                    _gap,
                    Expanded(
                      child: Text(
                        _t(
                          context,
                          '実行ログやソースコードは添付されません。',
                          'No logs or source code are attached.',
                        ),
                        style: _small,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
