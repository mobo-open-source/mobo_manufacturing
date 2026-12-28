import 'package:flutter/material.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';

import 'mobo_theme.dart';

/// The app's one loading animation, as in mobo Field Service and mobo Event:
/// the staggered "sound-wave" bars. Use it in place of
/// `CircularProgressIndicator` and the other loaders.
///
/// Sizing: with an explicit [size] it is that big; inside a tight box (a
/// `SizedBox(width: 18, height: 18)`) it fills the box; otherwise it is 40.
class MoboLoader extends StatelessWidget {
  const MoboLoader({super.key, this.color, this.size});

  /// Defaults to the brand colour.
  final Color? color;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final resolved = color ?? MoboTheme.primaryColor;
    final fixed = size;
    if (fixed != null) {
      return LoadingAnimationWidget.staggeredDotsWave(
        color: resolved,
        size: fixed,
      );
    }
    return LayoutBuilder(
      builder: (context, c) {
        final tight = c.hasTightWidth && c.hasTightHeight;
        final s = tight
            ? (c.maxWidth < c.maxHeight ? c.maxWidth : c.maxHeight)
            : 40.0;
        return Center(
          child: LoadingAnimationWidget.staggeredDotsWave(
            color: resolved,
            size: s,
          ),
        );
      },
    );
  }
}

/// A submit button's busy state, as in mobo Field Service: the loader then the
/// label — "▂▅▃ Saving…". The button's child while its request is in flight.
///
/// The button keeps its brand colour meanwhile ([busyButtonStyle]): grey only
/// ever means "the form is not complete yet".
class ButtonLoading extends StatelessWidget {
  const ButtonLoading({
    super.key,
    this.label = 'Saving...',
    this.color = Colors.white,
    this.fontSize = 15,
    this.loaderSize = 28,
  });

  final String label;
  final Color color;
  final double fontSize;

  /// Smaller in compact (non-48px) buttons so loading doesn't make them grow.
  final double loaderSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        LoadingAnimationWidget.staggeredDotsWave(
          color: color,
          size: loaderSize,
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

/// The disabled colours of a filled submit button, in every form and dialog:
/// #BDBDBD (grey[700] in dark mode) with white text while the form is not
/// complete — and the brand colour while it is [busy] saving, so a save in
/// flight never looks like a form that cannot be sent.
({Color background, Color foreground}) disabledButtonColors(
  bool isDark, {
  bool busy = false,
}) => (
  background: busy
      ? MoboTheme.primaryColor
      : MoboTheme.disabledButtonFillOn(isDark),
  foreground: MoboTheme.disabledButtonText,
);
