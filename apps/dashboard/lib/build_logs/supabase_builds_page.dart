import 'dart:async';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/build_logs/chips/job_status.dart';
import 'package:dashboard/build_logs/supabase_builds.dart';
import 'package:dashboard/team/supabase_team_card.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class SupabaseBuildLink extends HookWidget {
  const SupabaseBuildLink({
    super.key,
    required this.client,
    required this.jobId,
  });
  final SupabaseClient client;
  final String jobId;

  @override
  Widget build(BuildContext context) {
    final revision = useState(0);
    final team = useFuture(
      useMemoized(() => SupabaseBuilds.forJob(client, jobId), [
        client,
        jobId,
        revision.value,
      ]),
      preserveState: false,
    );
    if (team.data case final api?) return _Detail(api: api, jobId: jobId);
    return Scaffold(
      appBar: AppBar(title: Text(context.t.logs.detailTitle)),
      body: team.connectionState == ConnectionState.done && !team.hasError
          ? Center(child: Text(context.t.logs.jobNotFound))
          : _Waiting(error: team.hasError, retry: () => revision.value++),
    );
  }
}

class SupabaseBuildsPage extends HookWidget {
  const SupabaseBuildsPage({
    super.key,
    required this.api,
    required this.teamName,
  });
  final SupabaseBuilds api;
  final String teamName;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final revision = useState(0);
    final jobs = useStream(useMemoized(api.recent, [api, revision.value]));
    void refresh() => revision.value++;

    Future<void> open(String id) async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _Detail(api: api, jobId: id),
        ),
      );
      if (context.mounted) refresh();
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('${t.logs.builds} · $teamName'),
        actions: [
          IconButton(
            onPressed: refresh,
            tooltip: t.common.reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _Body(
        child: switch (jobs.data) {
          [] => Center(child: Text(t.logs.emptyBuilds)),
          final list? => ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) => SupabaseTeamCard(
              child: _JobTile(job: list[i], onTap: () => open(list[i].id)),
            ),
          ),
          null => _Waiting(error: jobs.hasError, retry: refresh),
        },
      ),
    );
  }
}

class _Detail extends HookWidget {
  const _Detail({required this.api, required this.jobId});
  final SupabaseBuilds api;
  final String jobId;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final id = useState(jobId);
    final busy = useState(false);
    final revision = useState(0);
    final detail = useStream(
      useMemoized(() => api.detail(id.value), [api, id.value, revision.value]),
      preserveState: false,
    );
    void refresh() => revision.value++;
    Future<void> act(BuildJob job) async {
      if (busy.value) return;
      busy.value = true;
      try {
        if (job.active) {
          await api.cancel(job.id);
          if (context.mounted) refresh();
        } else {
          final retry = await api.retry(job.id);
          if (context.mounted) id.value = retry;
        }
      } catch (_) {
        if (context.mounted) {
          context.showSnackBarMessage(
            job.active ? t.common.operationFailed : t.logs.retryFailed,
          );
        }
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(t.logs.detailTitle)),
      body: _Body(
        child: switch (detail.data) {
          (job: final job, steps: final steps) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _JobTile(job: job),
              if (job.status == 'succeeded' && job.pullRequest != null)
                _Preview(key: ValueKey(job.id), api: api, jobId: job.id),
              if (job.active ||
                  (job.repository != null && job.status != 'skipped'))
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: busy.value || (job.active && job.cancelling)
                        ? null
                        : () => act(job),
                    icon: Icon(
                      job.active ? Icons.stop_circle_outlined : Icons.replay,
                    ),
                    label: Text(
                      job.active
                          ? job.cancelling
                                ? t.logs.cancelling
                                : t.logs.cancelBuild
                          : t.logs.retryJob,
                    ),
                  ),
                ),
              if (steps.isEmpty && !job.active) Text(t.logs.noSteps),
              // Keep the active step visible when the next command starts.
              for (final step in steps.reversed)
                ExpansionTile(
                  key: ValueKey((step.id, step == steps.last)),
                  initiallyExpanded: step == steps.last,
                  title: Text(t.logs.step(number: step.position)),
                  subtitle: Text(
                    [
                      _status(t, step.status).$1,
                      if (step.exitCode case final code?)
                        t.logs.exitCode(code: code),
                    ].join(' · '),
                  ),
                  children: [_Logs(api: api, step: step)],
                ),
            ],
          ),
          null => _Waiting(error: detail.hasError, retry: refresh),
        },
      ),
    );
  }
}

(String, ChipStatus) _status(Translations t, String status) => switch (status) {
  'queued' => (t.logs.queued, ChipStatus.queued),
  'running' => (t.logs.running, ChipStatus.inProgress),
  'succeeded' => (t.logs.succeeded, ChipStatus.success),
  'skipped' => (t.logs.skipped, ChipStatus.skipped),
  'timed_out' => (t.logs.timedOut, ChipStatus.fail),
  'cancelled' => (t.logs.cancelled, ChipStatus.cancelled),
  _ => (t.logs.failed, ChipStatus.fail),
};

class _JobTile extends StatelessWidget {
  const _JobTile({required this.job, this.onTap});
  final BuildJob job;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (label, status) = _status(context.t, job.status);
    final local = MaterialLocalizations.of(context);
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: status.backgroundColor,
        foregroundColor: status.foregroundColor,
        child: Icon(status.icon),
      ),
      title: Text(
        job.runNumber == null ? job.name : '#${job.runNumber}  ${job.name}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          [
            ?job.repository,
            if (job.pullRequest case final number?) '#$number',
            ?job.branch,
            if (job.sha case final sha?) sha.substring(0, 7),
          ].join(' · '),
          '$label · ${local.formatShortDate(job.created)} ${local.formatTimeOfDay(TimeOfDay.fromDateTime(job.created))}',
        ].where((s) => s.isNotEmpty).join('\n'),
      ),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
    );
  }
}

// Preview metadata is optional. A missing RPC on older installations must
// never prevent a member from reading the logs.
class _Preview extends HookWidget {
  const _Preview({super.key, required this.api, required this.jobId});
  final SupabaseBuilds api;
  final String jobId;

  @override
  Widget build(BuildContext context) {
    final preview = useFuture(
      useMemoized(() => api.preview(jobId), [api, jobId]),
      preserveState: false,
    ).data;
    final expired = useState(false);
    useEffect(() {
      if (preview == null) return null;
      final timer = Timer(
        preview.expiresAt.difference(DateTime.now()),
        () => expired.value = true,
      );
      return timer.cancel;
    }, [preview]);
    if (preview == null || expired.value) return const SizedBox.shrink();
    final local = MaterialLocalizations.of(context);
    final date = local.formatShortDate(preview.expiresAt);
    final time = local.formatTimeOfDay(
      TimeOfDay.fromDateTime(preview.expiresAt),
    );
    return ListTile(
      leading: const Icon(Icons.open_in_new),
      title: Text(context.t.logs.openPreview),
      subtitle: Text(context.t.logs.previewExpiresAt(date: '$date $time')),
      onTap: () async {
        if (!preview.expiresAt.isAfter(DateTime.now())) {
          expired.value = true;
          return;
        }
        try {
          final opened = await launchUrl(
            preview.url,
            mode: LaunchMode.externalApplication,
            webOnlyWindowName: '_blank',
          );
          if (opened) return;
        } catch (_) {
          // The platform could not launch a browser.
        }
        if (context.mounted) {
          context.showSnackBarMessage(context.t.common.operationFailed);
        }
      },
    );
  }
}

class _Logs extends HookWidget {
  const _Logs({required this.api, required this.step});
  final SupabaseBuilds api;
  final BuildStep step;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final history = useState(<int>[]);
    final revision = useState(0);
    final data = useStream(
      useMemoized(
        () => api.logs(step, before: history.value.lastOrNull),
        [api, step, history.value, revision.value],
      ),
      preserveState: false,
    );
    final page = data.data;
    if (page == null) {
      return _Waiting(error: data.hasError, retry: () => revision.value++);
    }
    if (page.entries.isEmpty) {
      return Text(
        step.status == 'running' ? t.common.loading : t.logs.unavailable,
      );
    }
    return Column(
      children: [
        Wrap(
          children: [
            if (page.before case final before?)
              TextButton(
                onPressed: () => history.value = [...history.value, before],
                child: Text(t.logs.older),
              ),
            if (history.value.isNotEmpty)
              TextButton(
                onPressed: () =>
                    history.value = [...history.value]..removeLast(),
                child: Text(t.logs.newer),
              ),
            if (history.value.length > 1)
              TextButton(
                onPressed: () => history.value = [],
                child: Text(t.logs.latest),
              ),
          ],
        ),
        Container(
          width: double.infinity,
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .55,
          ),
          color: const Color(0xff171a20),
          child: SingleChildScrollView(
            reverse: true,
            primary: false,
            padding: const EdgeInsets.all(12),
            child: SelectableText.rich(
              TextSpan(
                children: [
                  for (final entry in page.entries)
                    TextSpan(
                      text: entry['text'] as String,
                      style: entry['stream'] == 'stderr'
                          ? const TextStyle(color: Color(0xffffada6))
                          : null,
                    ),
                ],
              ),
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 13,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: child,
      ),
    ),
  );
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.error, required this.retry});
  final bool error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Center(
    child: error
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.t.common.operationFailed),
              TextButton(onPressed: retry, child: Text(context.t.common.retry)),
            ],
          )
        : const CircularProgressIndicator.adaptive(),
  );
}
