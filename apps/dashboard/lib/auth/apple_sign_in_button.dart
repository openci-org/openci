import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Apple's native control supplies the localized title, logo and VoiceOver.
class AppleSignInButton extends StatefulWidget {
  const AppleSignInButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  State<AppleSignInButton> createState() => _AppleSignInButtonState();
}

class _AppleSignInButtonState extends State<AppleSignInButton> {
  static const _viewType = 'org.openci.dashboard/apple_button';
  MethodChannel? _button;

  @override
  void dispose() {
    _button?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 44,
      child: AppKitView(
        key: ValueKey((enabled, dark, widget.label)),
        viewType: _viewType,
        creationParams: {
          'enabled': enabled,
          'dark': dark,
          'label': widget.label,
        },
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: (id) {
          if (!mounted) return;
          _button?.setMethodCallHandler(null);
          _button = MethodChannel('$_viewType/$id')
            ..setMethodCallHandler((call) async {
              if (call.method == 'pressed') widget.onPressed?.call();
            });
        },
      ),
    );
  }
}
