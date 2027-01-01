import 'package:dashboard/app_strings.dart';
import 'package:material_ui/material_ui.dart';

enum ChipStatus {
  queued(Icons.schedule),
  inProgress(Icons.play_circle_outline),
  fail(Icons.error_outline),
  timedOut(Icons.timer_off_outlined),
  success(Icons.check_circle_outline),
  cancelled(Icons.block),
  skipped(Icons.skip_next_outlined);

  const ChipStatus(this.icon);
  final IconData icon;

  factory ChipStatus.from(String status) => switch (status) {
    'queued' => queued,
    'running' => inProgress,
    'succeeded' => success,
    'skipped' => skipped,
    'timed_out' => timedOut,
    'cancelled' => cancelled,
    _ => fail,
  };

  bool get failed => this == fail || this == timedOut;

  String label(Translations t) => switch (this) {
    queued => t.logs.queued,
    inProgress => t.logs.running,
    success => t.logs.succeeded,
    skipped => t.logs.skipped,
    timedOut => t.logs.timedOut,
    cancelled => t.logs.cancelled,
    fail => t.logs.failed,
  };

  Color color(ColorScheme colors) => switch (this) {
    fail || timedOut => colors.error,
    success =>
      colors.brightness == Brightness.light
          ? const Color(0xff006c4e)
          : const Color(0xff95d5b9),
    inProgress => colors.primary,
    _ => colors.onSurfaceVariant,
  };
}
