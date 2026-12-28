import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/providers/motion_provider.dart';

/// The route every screen of the app opens with.
///
/// On iOS it is the platform's own page route: the page slides in, and a swipe
/// from the left edge takes it back. The app used to open screens with a
/// `PageRouteBuilder` fade, which has no such gesture — only the back arrow
/// closed them. Elsewhere the page fades in, as before.
///
/// With *Reduce motion* on, the page appears without animating; on iOS the
/// swipe still works, it just has nothing to animate on its own.
class AppPageRoute<T> extends MaterialPageRoute<T> {
  final bool reduceMotion;

  AppPageRoute({
    required super.builder,
    this.reduceMotion = false,
    super.settings,
    super.fullscreenDialog,
  });

  /// Reads *Reduce motion* from the app's settings above [context], when they
  /// are there (a test may have none).
  factory AppPageRoute.of(BuildContext context, Widget page) {
    var reduceMotion = false;
    try {
      reduceMotion = Provider.of<MotionProvider>(
        context,
        listen: false,
      ).reduceMotion;
    } catch (_) {
      // No settings above this screen: animate as usual.
    }
    return AppPageRoute<T>(builder: (_) => page, reduceMotion: reduceMotion);
  }

  /// Whether this platform pages with a back swipe (iOS, macOS).
  static bool get _swipesBack =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration => transitionDuration;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // The Cupertino transition is what carries the edge-swipe gesture.
    if (_swipesBack) {
      return CupertinoRouteTransitionMixin.buildPageTransitions<T>(
        this,
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    if (reduceMotion) return child;
    return FadeTransition(opacity: animation, child: child);
  }
}
