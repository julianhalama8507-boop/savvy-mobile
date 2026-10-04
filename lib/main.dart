import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app/app_gate.dart';
import 'app/app.dart';
import 'core/config/app_config.dart';
import 'core/config/local_storage.dart';
import 'core/observability/analytics.dart';
import 'core/observability/analytics_events.dart';
import 'core/observability/observability_bootstrap.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // A Release build that would talk to localhost / cleartext HTTP is a broken
  // build: stop before any session, telemetry or network work and say so.
  final configProblem = AppConfig.releaseConfigProblem();
  if (configProblem != null) {
    runApp(ReleaseConfigErrorApp(problem: configProblem));
    return;
  }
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

/// Shown instead of the app when a Release build carries an invalid API
/// address. Deliberately dependency-free: no providers, no network.
class ReleaseConfigErrorApp extends StatelessWidget {
  const ReleaseConfigErrorApp({super.key, required this.problem});

  final String problem;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'POLAWARE ist in dieser Version nicht korrekt konfiguriert.',
                    key: Key('release-config-error-title'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    problem,
                    key: const Key('release-config-error-detail'),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
