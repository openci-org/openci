import 'package:dashboard/utilities/crash_reporting.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Reporter extends Fake implements FirebaseCrashlytics {
  final reports = <(Object, StackTrace?, Object?, bool)>[];

  @override
  Future<void> recordError(
    dynamic exception,
    StackTrace? stack, {
    dynamic reason,
    Iterable<Object> information = const [],
    bool? printDetails,
    bool fatal = false,
  }) async {
    reports.add((exception as Object, stack, reason, fatal));
  }
}

void main() {
  test(
    'reports a failed provider once as non-fatal with its name and stack',
    () {
      final reporter = _Reporter();
      final container = ProviderContainer.test(
        observers: [CrashReportingObserver(reporter)],
      );
      final error = StateError('failed');
      final provider = Provider<int>((ref) => throw error, name: 'team');
      expect(() => container.read(provider), throwsA(anything));
      final (exception, stack, name, fatal) = reporter.reports.single;
      expect(exception, same(error));
      expect(stack, isNotNull);
      expect(name, 'team');
      expect(fatal, isFalse);
    },
  );
}
