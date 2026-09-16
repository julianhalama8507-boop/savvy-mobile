import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';
import 'package:savvy/features/onboarding/state/onboarding_status_controller.dart';

import 'onboarding_resume_controller_test.dart' show FakeOnboardingRepository, makeContainer;
import 'support/fake_analytics.dart';

/// SPEC-028: `onboarding_started`/`onboarding_completed` instrumentation.
/// Reuses `onboarding_resume_controller_test.dart`'s existing
/// `FakeOnboardingRepository`/`makeContainer` — no new backend fake needed.
void main() {
  late FakeAnalytics fake;

  setUp(() => analytics = fake = FakeAnalytics());
  tearDown(() => analytics = const NoOpAnalytics());

  test('onboarding_started fires exactly once when the flow controller is '
      'first created — not on every rebuild', () async {
    final container = await makeContainer(FakeOnboardingRepository());

    // First read creates the provider (fires once).
    container.read(onboardingFlowProvider);
    // A second read of an already-live AutoDisposeNotifier is a cache hit,
    // never a second `build()` — proving this isn't a per-access counter.
    container.read(onboardingFlowProvider);

    expect(fake.captured.whereType<OnboardingStarted>(), hasLength(1));
  });

  test('onboarding_completed fires only after the backend confirms '
      'has_completed_onboarding == true', () async {
    final repo = FakeOnboardingRepository();
    // makeContainer also keeps `onboardingFlowProvider` alive (see that
    // helper's own comment), so `OnboardingStarted` is expected here too —
    // this test only asserts `OnboardingCompleted`'s own firing contract.
    final container = await makeContainer(repo);

    await container.read(onboardingStatusProvider.notifier).complete('ws-1');

    expect(repo.completeCallCount, 1);
    expect(fake.captured.whereType<OnboardingCompleted>(), hasLength(1));
  });

  test('a failed completion call never emits onboarding_completed', () async {
    final repo = FakeOnboardingRepository()..completeShouldFail = true;
    final container = await makeContainer(repo);

    await expectLater(
      container.read(onboardingStatusProvider.notifier).complete('ws-1'),
      throwsException,
    );

    expect(fake.captured.whereType<OnboardingCompleted>(), isEmpty);
  });

  test('onboarding_completed never carries any onboarding answer/profile value', () {
    const event = OnboardingCompleted();
    expect(event.properties, isEmpty);
  });

  group('SPEC-028 hardening: recoverable_error(onboarding) boundary', () {
    test('a genuine infrastructure failure on final submit emits '
        'recoverable_error(flow: onboarding, category: server)', () async {
      final repo = FakeOnboardingRepository()
        ..completeError = const ApiException(message: 'x', statusCode: 503);
      final container = await makeContainer(repo);

      await container.read(onboardingFlowProvider.notifier).finish();

      final event = fake.captured.whereType<RecoverableErrorEvent>().single;
      expect(event.flow, RecoverableErrorFlow.onboarding);
      expect(event.category, RecoverableErrorCategory.server);
    });

    test('a missing-prerequisite (422) final-submit failure never emits '
        'recoverable_error — an expected, already-handled outcome', () async {
      final repo = FakeOnboardingRepository()
        ..completeError = const ApiException(message: 'x', statusCode: 422);
      final container = await makeContainer(repo);

      await container.read(onboardingFlowProvider.notifier).finish();

      expect(fake.captured.whereType<RecoverableErrorEvent>(), isEmpty);
    });
  });
}
