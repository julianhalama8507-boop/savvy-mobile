import 'package:flutter/material.dart';

import '../../../core/design/spacing.dart';

/// POL-57 — the Account step inside [AuthCardShell]: the FIRST step after
/// Cold Open (account credentials before identity).
///
/// Purely local UI state: nothing is sent to the backend and no account is
/// created here. [onSubmit] only fires with validated credentials; the
/// pre-auth flow holds them in memory until the Name step, which performs
/// the ONE canonical `SessionController.register` call once every required
/// field exists. Coming back from the Name step re-mounts this view with
/// the previously entered values ([initialEmail]/[initialPassword]).
class AccountStepView extends StatefulWidget {
  const AccountStepView({
    super.key,
    required this.initialEmail,
    required this.initialPassword,
    required this.onBack,
    required this.onSubmit,
  });

  final String initialEmail;
  final String initialPassword;

  /// Returns to the Cold Open.
  final VoidCallback onBack;

  /// Fires with the trimmed e-mail and the untouched password once both
  /// validate.
  final void Function(String email, String password) onSubmit;

  @override
  State<AccountStepView> createState() => _AccountStepViewState();
}

class _AccountStepViewState extends State<AccountStepView> {
  final _formKey = GlobalKey<FormState>();
  late final _emailController = TextEditingController(
    text: widget.initialEmail,
  );
  late final _passwordController = TextEditingController(
    text: widget.initialPassword,
  );

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    widget.onSubmit(_emailController.text.trim(), _passwordController.text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              button: true,
              label: 'Zurück',
              child: IconButton(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back_rounded),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              ),
            ),
          ),
          const SizedBox(height: Spacing.sm),
          Text('Wie erreichen wir dich?', style: theme.textTheme.headlineSmall),
          const SizedBox(height: Spacing.xl),
          TextFormField(
            controller: _emailController,
            decoration: const InputDecoration(labelText: 'E-Mail'),
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            validator:
                (v) =>
                    (v == null || !v.contains('@'))
                        ? 'Gültige E-Mail eingeben'
                        : null,
          ),
          const SizedBox(height: Spacing.lg),
          TextFormField(
            controller: _passwordController,
            decoration: const InputDecoration(labelText: 'Passwort'),
            obscureText: true,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.newPassword],
            validator:
                (v) =>
                    (v == null || v.length < 8) ? 'Mindestens 8 Zeichen' : null,
            onFieldSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: Spacing.xl),
          FilledButton(onPressed: _submit, child: const Text('Weiter')),
        ],
      ),
    );
  }
}
