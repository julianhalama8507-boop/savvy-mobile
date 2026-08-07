import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/app_gate.dart';
import 'app/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: SavvyApp()));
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
