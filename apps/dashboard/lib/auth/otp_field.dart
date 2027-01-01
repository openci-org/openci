import 'package:dashboard/app_strings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

/// Six visual slots backed by one field for native autofill, paste and editing.
class OtpField extends HookWidget {
  const OtpField({
    super.key,
    required this.controller,
    required this.readOnly,
    required this.invalid,
    required this.onChanged,
    required this.onSubmitted,
  });

  static const length = 6;
  static const _gap = 10.0;
  static const _mask = '•';

  final TextEditingController controller;
  final bool readOnly;
  final bool invalid;
  final VoidCallback onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final focus = useListenable(useFocusNode());
    final selection = useListenable(controller).selection;
    final active = focus.hasFocus && !readOnly && selection.isCollapsed
        ? selection.extentOffset
        : -1;

    Widget slot(int index) {
      final highlight = index == active && !invalid;
      return Expanded(
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              width: highlight || invalid ? 2 : 1,
              color: invalid
                  ? colors.error
                  : highlight
                  ? colors.primary
                  : colors.outline,
            ),
          ),
          child: highlight && index == controller.text.length
              ? Container(height: 26, width: 2, color: colors.primary)
              : null,
        ),
      );
    }

    final style = theme.textTheme.headlineMedium!.copyWith(letterSpacing: 0);
    final maskWidth = TextPainter.computeWidth(
      text: TextSpan(text: _mask, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    );

    return SizedBox(
      height: 58,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Flutter distributes letter spacing on both sides of each glyph.
          // Include half a gutter on each edge so the glyphs line up with the cells.
          final pitch = (constraints.maxWidth + _gap) / length;
          return Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              Row(spacing: _gap, children: List.generate(length, slot)),
              Positioned(
                top: 0,
                bottom: 0,
                left: -_gap / 2,
                right: -_gap / 2,
                child: Semantics(
                  label: context.t.auth.enterCode,
                  child: TextField(
                    controller: controller,
                    focusNode: focus,
                    readOnly: readOnly,
                    autofocus: true,
                    obscureText: true,
                    obscuringCharacter: _mask,
                    showCursor: false,
                    style: style.copyWith(letterSpacing: pitch - maskWidth),
                    enableSuggestions: false,
                    autocorrect: false,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                    textAlignVertical: TextAlignVertical.center,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(length),
                    ],
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => onSubmitted(),
                    onChanged: (_) => onChanged(),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
