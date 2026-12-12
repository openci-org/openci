import 'dart:async';
import 'dart:io';

Future<void> openCIRunZonedGuarded(
  Future<void> Function() body, {
  void Function(int) exitProcess = exit,
}) async => runZonedGuarded(body, (error, stackTrace) {
  stderr.writeln('FATAL UNCAUGHT ERROR: $error');
  stderr.writeln(stackTrace);
  exitProcess(1);
});
