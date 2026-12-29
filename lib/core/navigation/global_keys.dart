import 'package:flutter/material.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Lets a widget find out when another route — a page, dialog or bottom sheet —
/// is pushed over the one it lives in (`RouteAware.didPushNext`). Registered on
/// the root `MaterialApp`, which is the app's only navigator.
final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();
