import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/features/availability/data/calendar_availability_adapter.dart';
import 'package:savvy/features/availability/models/availability_models.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/availability/widgets/availability_profile_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_analytics.dart';

class _FakeCalendarAdapter implements CalendarAvailabilityAdapter {
  AvailabilityPermissionState requestResult = AvailabilityPermissionState.granted;
  int requestPermissionCalls = 0;
  int checkPermissionCalls = 0;
  int openAppSettingsCalls = 0;

  @override
  Future<AvailabilityPermissionState> checkPermission() async {
    checkPermissionCalls++;
    return AvailabilityPermissionState.notDetermined;
  }

  @override
  Future<AvailabilityPermissionState> requestPermission() async {
    requestPermissionCalls++;
    return requestResult;
  }

  @override
  Future<List<RawAvailabilityEventFact>> eventsOverlapping({
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async =>
      const [];

  @override
  Future<void> openAppSettings() async {
    openAppSettingsCalls++;
  }
}

Future<_FakeCalendarAdapter> _pumpSection(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final adapter = _FakeCalendarAdapter();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        calendarAvailabilityAdapterProvider.overrideWithValue(adapter),
      ],
      child: const MaterialApp(
        home: Scaffold(body: AvailabilityProfileSection()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return adapter;
}

void main() {
  tearDown(() => analytics = const NoOpAnalytics());

  testWidgets('initial render never requests the OS permission dialog', (tester) async {
    final adapter = await _pumpSection(tester);

    expect(adapter.requestPermissionCalls, 0);
    expect(find.text('Nicht verbunden'), findsOneWidget);
    expect(find.text('Kalender verbinden'), findsOneWidget);
  });

  testWidgets('tapping "Kalender verbinden" shows the explanation FIRST — no prompt yet', (tester) async {
    final adapter = await _pumpSection(tester);

    await tester.tap(find.text('Kalender verbinden'));
    await tester.pumpAndSettle();

    expect(find.text('Verstanden, verbinden'), findsOneWidget);
    expect(adapter.requestPermissionCalls, 0,
        reason: 'the OS dialog must only appear after explicit confirmation of the explanation');
  });

  testWidgets('confirming the explanation is the ONLY thing that triggers the OS permission dialog', (tester) async {
    final fakeAnalytics = FakeAnalytics();
    analytics = fakeAnalytics;
    final adapter = await _pumpSection(tester);

    await tester.tap(find.text('Kalender verbinden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verstanden, verbinden'));
    await tester.pumpAndSettle();

    expect(adapter.requestPermissionCalls, 1);
    expect(find.text('Verbunden'), findsOneWidget);
    expect(fakeAnalytics.captured.map((e) => e.name),
        ['availability_permission_prompted', 'availability_permission_granted']);
  });

  testWidgets('cancelling the explanation dialog never prompts', (tester) async {
    final adapter = await _pumpSection(tester);

    await tester.tap(find.text('Kalender verbinden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();

    expect(adapter.requestPermissionCalls, 0);
    expect(find.text('Nicht verbunden'), findsOneWidget);
  });

  testWidgets('a denied permission renders a working, non-blocking state with a settings retry path',
      (tester) async {
    final adapter = await _pumpSection(tester);
    adapter.requestResult = AvailabilityPermissionState.denied;

    await tester.tap(find.text('Kalender verbinden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verstanden, verbinden'));
    await tester.pumpAndSettle();

    expect(find.text('Zugriff verweigert'), findsOneWidget);
    expect(find.text('In Einstellungen öffnen'), findsOneWidget);

    await tester.tap(find.text('In Einstellungen öffnen'));
    await tester.pumpAndSettle();
    expect(adapter.openAppSettingsCalls, 1);
    // The app itself is still fully usable — nothing crashed or blocked.
    expect(tester.takeException(), isNull);
  });

  testWidgets('never shows event content — only this app\'s own connect/permission state', (tester) async {
    await _pumpSection(tester);

    // The whole point of this section: it can only ever render POLAWARE's
    // own closed vocabulary of states, never anything calendar-content-shaped.
    for (final forbidden in ['Meeting', 'Termin:', '@', 'Ort:']) {
      expect(find.textContaining(forbidden), findsNothing);
    }
  });
}
