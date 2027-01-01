part of 'supabase_builds_page.dart';

AppBar _logBar(
  BuildContext context, {
  required String label,
  required int? number,
  required ValueNotifier<String?> filter,
  List<Widget> actions = const [],
}) {
  final colors = Theme.of(context).colorScheme;
  final hint = context.t.logs.search;
  if (filter.value != null) {
    return AppBar(
      toolbarHeight: 80,
      titleSpacing: 12,
      backgroundColor: colors.surfaceContainerLowest,
      automaticallyImplyLeading: false,
      title: SearchBar(
        autoFocus: true,
        leading: BackButton(onPressed: () => filter.value = null),
        hintText: hint,
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(colors.surfaceContainerHigh),
        onChanged: (value) => filter.value = value,
        textInputAction: TextInputAction.search,
      ),
    );
  }
  return AppBar(
    backgroundColor: colors.surfaceContainerLowest,
    titleSpacing: 8,
    title: _Title(label: label, number: number),
    actionsPadding: const EdgeInsets.only(right: 8),
    actions: [
      IconButton(
        onPressed: () => filter.value = '',
        tooltip: hint,
        icon: const Icon(Icons.search),
      ),
      ...actions,
    ],
  );
}

class _Logs extends HookWidget {
  const _Logs({
    required this.api,
    required this.step,
    required this.number,
    this.query,
    this.fullscreen = false,
    this.initialHistory = const [],
  });
  final SupabaseBuilds api;
  final BuildStep step;
  final int? number;
  final String? query;
  final bool fullscreen;
  final List<int> initialHistory;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final colors = Theme.of(context).colorScheme;
    final history = useState(initialHistory);
    final revision = useState(0);
    final filter = useState<String?>(null);
    // Only the visible viewer should follow this step over Realtime.
    final visible = ModalRoute.isCurrentOf(context) != false;
    final data = useStream(
      useMemoized(
        () => visible ? api.logs(step, before: history.value.lastOrNull) : null,
        [visible, api, step, history.value, revision.value],
      ),
      preserveState: false,
    );
    final page = data.data;
    final live = step.status == 'running' && history.value.isEmpty;
    final term = (fullscreen ? filter.value : query)?.trim() ?? '';
    final entries = page?.entries ?? const [];
    final output = useMemoized(
      () => _output(entries, term),
      [entries, term],
    );

    Future<void> copy() async {
      try {
        await Clipboard.setData(ClipboardData(text: output.toPlainText()));
        if (context.mounted) context.showSnackBarMessage(t.logs.copied);
      } catch (_) {
        if (context.mounted) {
          context.showSnackBarMessage(t.common.operationFailed);
        }
      }
    }

    final controls = Wrap(
      alignment: WrapAlignment.center,
      children: [
        if (page?.before case final before?)
          TextButton.icon(
            onPressed: () => history.value = [...history.value, before],
            icon: const Icon(Icons.expand_less),
            label: Text(t.logs.older),
          ),
        if (history.value.isNotEmpty)
          TextButton.icon(
            onPressed: () => history.value = [...history.value]..removeLast(),
            icon: const Icon(Icons.expand_more),
            label: Text(t.logs.newer),
          ),
        if (history.value.length > 1)
          TextButton.icon(
            onPressed: () => history.value = [],
            icon: const Icon(Icons.south),
            label: Text(t.logs.latest),
          ),
      ],
    );

    Widget content;
    if (page == null) {
      content = _Waiting(error: data.hasError, retry: () => revision.value++);
    } else if (entries.isEmpty || output.children!.isEmpty) {
      content = Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          entries.isNotEmpty
              ? t.logs.noMatches
              : live
              ? t.common.loading
              : t.logs.unavailable,
        ),
      );
    } else {
      content = Container(
        width: double.infinity,
        constraints: fullscreen
            ? null
            : BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .42,
              ),
        decoration: BoxDecoration(
          color: fullscreen ? const Color(0xff242329) : colors.inverseSurface,
          borderRadius: fullscreen ? null : BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            key: ValueKey((step.id, history.value.lastOrNull)),
            reverse: true,
            primary: false,
            child: Container(
              constraints: BoxConstraints(minHeight: constraints.minHeight),
              padding: EdgeInsets.all(fullscreen ? 20 : 12),
              alignment: Alignment.topLeft,
              child: SelectableText.rich(
                output,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'Roboto Mono',
                  fontFamilyFallback: ['monospace', 'Noto Sans JP'],
                  fontSize: 13,
                  height: 1.8,
                ),
              ),
            ),
          ),
        ),
      );
    }
    final copyButton = IconButton(
      onPressed: output.children!.isEmpty ? null : copy,
      icon: const Icon(Icons.content_copy_outlined, size: 20),
      tooltip: t.logs.copy,
    );
    if (fullscreen) {
      return Scaffold(
        backgroundColor: colors.surfaceContainerLowest,
        appBar: _logBar(
          context,
          label: t.logs.step(number: step.position),
          number: number,
          filter: filter,
          actions: [copyButton],
        ),
        body: SafeArea(
          child: Column(
            children: [
              controls,
              Expanded(child: content),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          controls,
          content,
          if (entries.isNotEmpty)
            Row(
              children: [
                copyButton,
                if (live)
                  Flexible(
                    child: Text(
                      t.logs.live,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                Expanded(
                  flex: 4,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => _Logs(
                            api: api,
                            step: step,
                            number: number,
                            fullscreen: true,
                            initialHistory: history.value,
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new),
                      label: Text(t.logs.expand),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

// Log entries are arbitrary fragments, so a match can span several entries.
TextSpan _output(List<Map<String, dynamic>> entries, String term) {
  if (term.isEmpty) {
    return TextSpan(
      children: [
        for (final entry in entries)
          TextSpan(
            text: entry['text'] as String,
            style: entry['stream'] == 'stderr'
                ? const TextStyle(color: Color(0xffffada6))
                : null,
          ),
      ],
    );
  }
  final needle = term.toLowerCase();
  final text = entries.map((entry) => entry['text']).join();
  return TextSpan(
    children: [
      for (final line in text.split('\n'))
        if (line.toLowerCase().contains(needle)) TextSpan(text: '$line\n'),
    ],
  );
}
