part of 'patrol_ci.dart';

Future<void> _stopGradleDaemon(
  String directory,
  PatrolProcessRunner processRunner,
) async {
  final android = p.absolute(directory, 'android');
  final wrapper = p.join(android, 'gradlew');
  const arguments = ['--stop'];
  final code = await processRunner(
    wrapper,
    arguments,
    workingDirectory: android,
  );
  if (code != 0) {
    throw ProcessException(
      wrapper,
      arguments,
      'Failed to stop Gradle daemons.',
      code,
    );
  }
}
