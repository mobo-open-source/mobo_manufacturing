import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// Whether [results] (from `connectivity_plus`) means the device is offline.
///
/// An empty answer is *unknown*, not offline: refusing to try because the
/// plugin said nothing would turn a harmless gap into a dead screen.
bool isOffline(List<ConnectivityResult> results) =>
    results.isNotEmpty && results.every((r) => r == ConnectivityResult.none);

/// Puts a strip above [child] while the device has no network connection, and
/// calls [onReconnected] when the connection comes back.
///
/// A screen that failed to load because it was offline uses the callback to
/// load again by itself, instead of waiting for the user to notice the
/// connection is back and press *Retry*.
///
/// It lays [child] out in an [Expanded], so it needs a parent with a bounded
/// height (the body of a `Scaffold`, a `Column`'s `Expanded`).
class ConnectivityBanner extends StatefulWidget {
  final Widget child;

  /// Runs once each time the device goes from offline to online.
  final VoidCallback? onReconnected;

  /// What the strip says.
  final String message;

  /// Replace the platform streams in tests.
  @visibleForTesting
  final Stream<List<ConnectivityResult>>? changes;

  @visibleForTesting
  final Future<List<ConnectivityResult>> Function()? check;

  const ConnectivityBanner({
    super.key,
    required this.child,
    this.onReconnected,
    this.message = 'No internet connection',
    this.changes,
    this.check,
  });

  @override
  State<ConnectivityBanner> createState() => _ConnectivityBannerState();
}

class _ConnectivityBannerState extends State<ConnectivityBanner> {
  bool _offline = false;
  StreamSubscription<List<ConnectivityResult>>? _subscription;

  @override
  void initState() {
    super.initState();

    // Neither call may bring the screen down: on a platform without the plugin
    // the banner simply never shows.
    try {
      final check = widget.check ?? () => Connectivity().checkConnectivity();
      check().then(_update).catchError((Object _) {});

      final changes = widget.changes ?? Connectivity().onConnectivityChanged;
      _subscription = changes.listen(_update, onError: (Object _) {});
    } catch (_) {
      // No connectivity plugin here: see above.
    }
  }

  void _update(List<ConnectivityResult> results) {
    if (!mounted) return;
    final offline = isOffline(results);
    if (offline == _offline) return;

    final reconnected = _offline && !offline;
    setState(() => _offline = offline);
    if (reconnected) widget.onReconnected?.call();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: _offline
              ? Container(
                  key: const ValueKey('offlineBanner'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: isDark
                      ? const Color(0xFF4A3D2D)
                      : const Color(0xFFFFF3E0),
                  child: Row(
                    children: [
                      Icon(
                        HugeIcons.strokeRoundedWifiOff01,
                        size: 18,
                        color: isDark
                            ? const Color(0xFFFFB74D)
                            : const Color(0xFFE65100),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.message,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? const Color(0xFFFFB74D)
                                : const Color(0xFFE65100),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        Expanded(child: widget.child),
      ],
    );
  }
}
