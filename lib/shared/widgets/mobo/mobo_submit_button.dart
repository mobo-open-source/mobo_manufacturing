import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';

import '../../../core/colors/app_colors.dart';
import 'mobo_theme.dart';

/// mobo CRM's submit button: 48px, full width, radius 12, an icon before a
/// bold 16px label. Grey while the form is not complete ([isReady] false);
/// while [isLoading] it stays the brand colour and shows the wave with
/// [loadingLabel] ("Scrapping...").
class MoboSubmitButton extends StatelessWidget {
  final String label;
  final String loadingLabel;
  final bool isLoading;
  final bool isReady;

  /// Null makes the button inert.
  final VoidCallback? onPressed;
  final IconData icon;

  const MoboSubmitButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loadingLabel = 'Saving...',
    this.isLoading = false,
    this.isReady = true,
    this.icon = HugeIcons.strokeRoundedFileAdd,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final filled = isLoading || isReady;
    final background = filled
        ? AppColors.primary
        : MoboTheme.disabledButtonFillOn(isDark);
    final foreground = filled ? Colors.white : MoboTheme.disabledButtonText;

    return SizedBox(
      height: 48,
      width: double.infinity,
      child: ElevatedButton(
        // Off while loading, but still drawn in the brand colour: grey only
        // ever means "the form is not complete yet".
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shadowColor: Colors.transparent,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          backgroundColor: background,
          foregroundColor: foreground,
          disabledBackgroundColor: background,
          disabledForegroundColor: foreground,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isLoading)
              LoadingAnimationWidget.staggeredDotsWave(
                color: foreground,
                size: 20,
              )
            else
              Icon(icon, color: foreground, size: 22),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                isLoading ? loadingLabel : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  color: foreground,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
