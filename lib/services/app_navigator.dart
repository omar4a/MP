import 'package:flutter/material.dart';

class AppRouteObserver extends NavigatorObserver {
  String? currentRoute;

  void _update(Route<dynamic>? route) {
    if (route is PageRoute) {
      currentRoute = route.settings.name;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _update(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _update(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _update(newRoute);
  }
}

class AppNavigator {
  AppNavigator._();

  static final GlobalKey<NavigatorState> key = GlobalKey<NavigatorState>();
  static final AppRouteObserver observer = AppRouteObserver();
}
