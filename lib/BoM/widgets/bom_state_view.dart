import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../shared/widgets/no_results_empty_state.dart'
    show MoboOutlinedAction;

/// What a Bill of Materials screen shows in place of its content when there is
/// nothing to list or it could not be loaded: an illustration, a title, a short
/// message and one button.
///
/// It is centred in the space it is given and never scrolls. The whole block is
/// scaled down to fit when the space is small (a landscape phone, the keyboard,
/// a large text size) instead of overflowing or becoming a scroll view, so it
/// reads the same everywhere.
class BomStateView extends StatelessWidget {
  final String lottie;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const BomStateView({
    super.key,
    required this.lottie,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  });

  /// Loading failed. [message] is what went wrong, in words.
  const BomStateView.error({
    super.key,
    required String this.message,
    required VoidCallback this.onAction,
    this.title = 'Something went wrong',
    this.actionLabel = 'Retry',
  }) : lottie = 'assets/Error_404.json';

  /// Nothing to list.
  const BomStateView.empty({
    super.key,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  }) : lottie = 'assets/empty_ghost.json';

  static const double _illustration = 240;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final text = message;
    final label = actionLabel;
    final action = onAction;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? (constraints.maxWidth - 48).clamp(0.0, 420.0)
            : 420.0;

        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            // Scales the whole block down when it is taller than the space.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: _illustration,
                      height: _illustration,
                      child: Lottie.asset(
                        lottie,
                        fit: BoxFit.contain,
                        repeat: true,
                        animate: true,
                      ),
                    ),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF1A1A1A),
                      ),
                    ),
                    if (text != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        text,
                        textAlign: TextAlign.center,
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.35,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                    if (label != null && action != null) ...[
                      const SizedBox(height: 16),
                      MoboOutlinedAction(label: label, onPressed: action),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
