import 'package:dashboard/app_strings.dart';
import 'package:dashboard/cicd_log/detail/patrol_recordings.dart';
import 'package:dashboard/generated/builds/builds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

void main() {
  testWidgets(
    'shows playable recordings across attempts and hides expired links',
    (tester) async {
      const key = (teamId: 'team', jobId: 'job');
      GetBuildJobRecordingsRecordings video(
        String name,
        int run,
        Duration untilExpiry,
      ) => GetBuildJobRecordingsRecordings.fromJson({
        'fileName': 'patrol_${name}_emulator-5554_1800000000000.mp4',
        'expiresAt': DateTime.now().toUtc().add(untilExpiry).toIso8601String(),
        'playbackUrl': 'https://storage.example/$name',
        'run': {'runNumber': run.toString()},
      });
      final rows = [
        video('retry', 2, const Duration(days: 3)),
        video('failed', 1, const Duration(days: 2)),
        video('expired', 1, const Duration(seconds: -1)),
      ];
      await tester.pumpWidget(
        TranslationProvider(
          child: ProviderScope(
            overrides: [
              patrolRecordingsProvider(
                key,
              ).overrideWith((ref) => Stream.value(rows)),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: PatrolRecordings(teamId: 'team', jobId: 'job'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('retry emulator-5554'), findsOneWidget);
      expect(find.text('failed emulator-5554'), findsOneWidget);
      expect(find.textContaining('expired'), findsNothing);
      expect(find.byIcon(Icons.play_circle_outline), findsNWidgets(2));
    },
  );
}
