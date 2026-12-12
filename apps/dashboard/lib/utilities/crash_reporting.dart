import 'dart:async';

import 'package:dashboard/firebase_options.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<FirebaseCrashlytics?> initializeCrashReporting() async {
  if (kIsWeb ||
      !const {
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }.contains(defaultTargetPlatform)) {
    return null;
  }
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final reporter = FirebaseCrashlytics.instance;
    await reporter.setCrashlyticsCollectionEnabled(!kDebugMode);
    if (kDebugMode) return null;
    FlutterError.onError = (details) {
      unawaited(reporter.recordFlutterFatalError(details));
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(reporter.recordError(error, stack, fatal: true));
      return true;
    };
    return reporter;
  } catch (error, stack) {
    debugPrint('Crash reporting unavailable: $error');
    debugPrintStack(stackTrace: stack);
    return null;
  }
}

final class CrashReportingObserver extends ProviderObserver {
  CrashReportingObserver(this.reporter);

  final FirebaseCrashlytics? reporter;

  @override
  void providerDidFail(
    ProviderObserverContext context,
    Object error,
    StackTrace stackTrace,
  ) {
    final providerName =
        context.provider.name ?? context.provider.runtimeType.toString();
    debugPrint('Provider "$providerName" failed: $error');
    debugPrintStack(stackTrace: stackTrace);
    unawaited(reporter?.recordError(error, stackTrace, reason: providerName));
  }
}
