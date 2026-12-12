import 'package:material_ui/material_ui.dart';

extension CircularProgressIndicatorExtensions on CircularProgressIndicator {
  Widget withCenter() => Center(child: this);

  Widget withScaffoldCenter() => Scaffold(
    body: withCenter(),
  );
}
