import 'package:flutter/material.dart';

/// Records the names of pushed routes so tests can assert that a nested
/// screen (e.g. `nested/kitchen`) was opened without building its content.
class RouteLog extends NavigatorObserver {
  final List<String?> pushed = [];
  final List<String?> replaced = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route.settings.name);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    replaced.add(newRoute?.settings.name);
  }

  bool get openedKitchen => pushed.contains('nested/kitchen');
  bool get openedNutrition =>
      pushed.contains('nested/nutrition') ||
      replaced.contains('nested/nutrition');
}
