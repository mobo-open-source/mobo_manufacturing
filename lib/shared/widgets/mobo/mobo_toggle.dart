import 'package:flutter/material.dart';

import 'mobo_theme.dart';

/// The app's on/off switch, as mobo Event's: a 56x32 pill, brand-filled with
/// a white knob when on; when off a brand outline and knob on a faint brand
/// wash in light mode, a grey outline in dark mode. Brand in both themes.
class MoboToggle extends StatelessWidget {
  final bool value;

  /// Null shows the switch without letting it be changed.
  final ValueChanged<bool>? onChanged;

  const MoboToggle({super.key, required this.value, this.onChanged});

  static const Duration _duration = Duration(milliseconds: 250);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const primary = MoboTheme.primaryColor;

    return Semantics(
      button: true,
      toggled: value,
      child: GestureDetector(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: AnimatedContainer(
          duration: _duration,
          curve: Curves.easeInOut,
          width: 56,
          height: 32,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: value
                ? primary
                : (isDark
                      ? Colors.transparent
                      : primary.withValues(alpha: 0.06)),
            border: Border.all(
              color: value ? primary : (isDark ? Colors.grey[400]! : primary),
              width: 2,
            ),
          ),
          child: AnimatedAlign(
            duration: _duration,
            curve: Curves.easeInOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: _duration,
              curve: Curves.easeInOut,
              width: 24,
              height: 24,
              margin: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? Colors.white : primary,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
