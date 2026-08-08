import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/calories/widgets/voice_log_sheet.dart';

/// SPEC-011B Phase 2 — the voice boundary must be visibly present and
/// honest: a microphone entry point exists, but it must never claim to be
/// listening, processing, or to have transcribed anything, since no audio
/// pipeline exists yet.
void main() {
  Future<void> pumpSheetTrigger(WidgetTester tester) {
    return tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showVoiceLogSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('microphone entry point opens a visible sheet', (tester) async {
    await pumpSheetTrigger(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Sprach-Logging'), findsOneWidget);
    expect(find.byIcon(Icons.mic_off_rounded), findsOneWidget);
  });

  testWidgets('states render as "not available", never a fake transcript',
      (tester) async {
    await pumpSheetTrigger(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Noch nicht verfügbar'), findsOneWidget);
    // No listening/processing/recording claim anywhere on screen, and
    // critically no invented transcript text.
    expect(find.textContaining('höre zu'), findsNothing);
    expect(find.textContaining('Verarbeite'), findsNothing);
    expect(find.byIcon(Icons.mic_rounded), findsNothing,
        reason: 'an active-recording icon would imply real capture');
  });

  testWidgets('offers the real, working manual-log path as a fallback',
      (tester) async {
    await pumpSheetTrigger(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Manuell eingeben'), findsOneWidget);
  });

  testWidgets('closes cleanly via the explicit close action', (tester) async {
    await pumpSheetTrigger(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();

    expect(find.text('Sprach-Logging'), findsNothing);
  });
}
