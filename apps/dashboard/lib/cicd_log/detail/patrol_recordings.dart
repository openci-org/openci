import 'package:dashboard/app_strings.dart';
import 'package:dashboard/build_logs/builds_connector_provider.dart';
import 'package:dashboard/generated/builds/builds.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

final patrolRecordingsProvider = StreamProvider.autoDispose
    .family<
      List<GetBuildJobRecordingsRecordings>,
      ({String teamId, String jobId})
    >((ref, key) async* {
      final connector = await ref.watch(buildsConnectorProvider.future);
      yield* connector
          .getBuildJobRecordings(teamId: key.teamId, jobId: key.jobId)
          .ref()
          .subscribe()
          .map((result) => result.data.recordings);
    });

class PatrolRecordings extends ConsumerWidget {
  const PatrolRecordings({
    super.key,
    required this.teamId,
    required this.jobId,
  });

  final String teamId;
  final String jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (teamId: teamId, jobId: jobId);
    final result = ref.watch(patrolRecordingsProvider(key));
    return result.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: Text(context.t.logs.recordingsUnavailable),
      ),
      data: (rows) {
        final active = rows.where(
          (row) => row.expiresAt.toDateTime().isAfter(DateTime.now()),
        );
        if (active.isEmpty) return const SizedBox.shrink();
        final locale = MaterialLocalizations.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                context.t.logs.recordings,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final row in active)
              ListTile(
                leading: const Icon(Icons.play_circle_outline),
                title: Text(
                  row.fileName
                      .replaceFirst('patrol_', '')
                      .replaceFirst(RegExp(r'_[0-9]{13}\.mp4$'), '')
                      .replaceAll('_', ' '),
                ),
                subtitle: Text(
                  context.t.logs.recordingExpiry(
                    run: row.run.runNumber.toString(),
                    date: locale.formatMediumDate(
                      row.expiresAt.toDateTime().toLocal(),
                    ),
                    time: locale.formatTimeOfDay(
                      TimeOfDay.fromDateTime(
                        row.expiresAt.toDateTime().toLocal(),
                      ),
                    ),
                  ),
                ),
                onTap: () async {
                  if (!row.expiresAt.toDateTime().isAfter(DateTime.now())) {
                    ref.invalidate(patrolRecordingsProvider(key));
                    return;
                  }
                  try {
                    if (await launchUrl(Uri.parse(row.playbackUrl))) return;
                  } on Exception {
                    // The browser or platform may not have a handler.
                  }
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(context.t.logs.recordingOpenFailed),
                      ),
                    );
                  }
                },
              ),
          ],
        );
      },
    );
  }
}
