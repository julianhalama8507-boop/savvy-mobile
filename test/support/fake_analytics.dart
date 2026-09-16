import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';

/// Records every call without touching any vendor SDK — swapped into the
/// process-wide `analytics` singleton for a test, then restored via
/// `tearDown(() => analytics = const NoOpAnalytics())` so no other test
/// file in the suite ever silently observes a non-NoOp analytics
/// singleton (see any file that imports this for the exact pattern).
class FakeAnalytics implements Analytics {
  final List<AnalyticsEvent> captured = [];
  final List<({String userId, String? workspaceMode})> identifyCalls = [];
  int resetCount = 0;

  @override
  void capture(AnalyticsEvent event) => captured.add(event);

  @override
  void identify(String userId, {String? workspaceMode}) =>
      identifyCalls.add((userId: userId, workspaceMode: workspaceMode));

  @override
  void reset() => resetCount++;
}
