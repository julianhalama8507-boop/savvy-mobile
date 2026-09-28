import 'package:flutter/material.dart';

import '../../../core/design/spacing.dart';

/// POL-57 Phase 3 — the first real unauthenticated product screen.
///
/// No auth call, no permissions, no questionnaire, no pricing, no
/// social-login buttons, no character selection, no fake recommendation —
/// exactly the headline and two CTAs the CTO approved. The empty space
/// between the headline and the top of the screen is deliberate: reserved
/// breathing room for the future onboarding character (Phase 4), rendered
/// as nothing at all rather than a placeholder box.
class ColdOpenView extends StatelessWidget {
  const ColdOpenView({
    super.key,
    required this.onPrimary,
    required this.onSecondary,
  });

  /// "Ja. Legen wir los." -> moves to the Name step.
  final VoidCallback onPrimary;

  /// "Ich habe schon ein Konto" -> moves to the login-only return path.
  final VoidCallback onSecondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: Spacing.xxl,
            vertical: Spacing.xl,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight - Spacing.xxl * 2,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Reserved CharacterStage space — intentionally empty.
                const SizedBox(height: 160),
                Semantics(
                  header: true,
                  child: Text(
                    'Bereit, weniger selbst überlegen zu müssen?',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      height: 1.15,
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton(
                      onPressed: onPrimary,
                      child: const Text('Ja. Legen wir los.'),
                    ),
                    const SizedBox(height: Spacing.md),
                    TextButton(
                      onPressed: onSecondary,
                      child: const Text('Ich habe schon ein Konto'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
