import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app/app_gate.dart';
import 'app/app.dart';
import 'core/config/local_storage.dart';
import 'core/observability/analytics.dart';
import 'core/observability/analytics_events.dart';
import 'core/observability/observability_bootstrap.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // SPEC-028: decides crash-reporting OWNERSHIP (Sentry's own SDK
  // integrations vs. POLAWARE's manual FlutterError/PlatformDispatcher
  // hooks — see ObservabilityBootstrap.CrashOwnership) and configures
  // analytics, then calls the app-launch callback below EXACTLY ONCE —
  // either directly, or wrapped in Sentry Flutter's own public, documented
  // `appRunner` lifecycle. Never blocks on vendor network reachability.
  await ObservabilityBootstrap.run(() async {
    // SPEC-011B Phase 2: resolved once, up front, so the onboarding local
    // resume cache can be read synchronously everywhere else — see
    // core/config/local_storage.dart.
    final prefs = await SharedPreferences.getInstance();
    analytics.capture(const AppStarted());
    runApp(ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const SavvyApp(),
    ));
  });
}

class SavvyAppGate extends StatelessWidget {
  const SavvyAppGate({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: AppGate(), // Hier startet jetzt der "Türsteher" direkt[cite: 5]
    );
  }
}
