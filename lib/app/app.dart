import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import 'app_gate.dart';

/// POLAWARE — Personal Life Operating System.
class SavvyApp extends StatelessWidget {
  const SavvyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'POLAWARE',
      theme: AppTheme.darkTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
      // AppGate enforces the mandatory SPEC-004 onboarding guard before
      // anything in RootShell is reachable.
      home: const AppGate(),
    );
  }
}
