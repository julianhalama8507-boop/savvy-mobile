import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app/app_gate.dart';
import 'app/app.dart';
import 'core/config/local_storage.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // SPEC-011B Phase 2: resolved once, up front, so the onboarding local
  // resume cache can be read synchronously everywhere else — see
  // core/config/local_storage.dart.
  final prefs = await SharedPreferences.getInstance();
  runApp(ProviderScope(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    child: const SavvyApp(),
  ));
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
