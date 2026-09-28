import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/spacing.dart';
import '../../../core/network/api_exception.dart';
import '../../auth/state/session_controller.dart';

/// POL-57 Phase 3 — the Account step inside [AuthCardShell].
///
/// Calls the real `SessionController.register(...)` — never `AuthRepository`
/// directly — and performs no navigation of its own. On success,
/// `sessionControllerProvider` resolves to a non-null [SessionData] and
/// [AppGate] naturally rebuilds past PreAuth; this widget only ever reads
/// the resulting state to decide whether to show an inline error.
class AccountStepView extends ConsumerStatefulWidget {
  const AccountStepView({
    super.key,
    required this.displayName,
    required this.onBack,
  });

  /// The trimmed name captured by [NameStepView], passed through unchanged
  /// as `SessionController.register`'s `displayName`.
  final String displayName;

  /// Returns to the Name step.
  final VoidCallback onBack;

  @override
  ConsumerState<AccountStepView> createState() => _AccountStepViewState();
}

class _AccountStepViewState extends ConsumerState<AccountStepView> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  String? _errorMessage;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _errorMessage = null);

    final notifier = ref.read(sessionControllerProvider.notifier);
    try {
      await notifier.register(
        email: _emailController.text.trim(),
        password: _passwordController.text,
        displayName: widget.displayName,
      );
      // POL-57 Phase 3 safety pass: the widget may have been disposed
      // during the await (e.g. the user navigated away, or a success
      // already swapped AppGate's subtree out from under this widget) —
      // `ref` is only safe to use while still mounted, so this must guard
      // BEFORE the read, not just before the following setState.
      if (!mounted) return;
      // A failure surfaces through sessionControllerProvider's AsyncError
      // state (read below), not an exception here — register() uses
      // AsyncValue.guard internally. Check the resulting state instead of
      // assuming success.
      final result = ref.read(sessionControllerProvider);
      if (result.hasError) {
        setState(() => _errorMessage = _describeError(result.error));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = _describeError(e));
    }
  }

  String _describeError(Object? error) {
    if (error is ApiException) return error.message;
    return 'Registrierung fehlgeschlagen: $error';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLoading = ref.watch(sessionControllerProvider).isLoading;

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
                onPressed: isLoading ? null : widget.onBack,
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
            enabled: !isLoading,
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
            enabled: !isLoading,
            validator:
                (v) =>
                    (v == null || v.length < 8) ? 'Mindestens 8 Zeichen' : null,
            onFieldSubmitted: (_) {
              if (!isLoading) _submit();
            },
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: Spacing.lg),
            Text(
              _errorMessage!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
          const SizedBox(height: Spacing.xl),
          Semantics(
            button: true,
            enabled: !isLoading,
            label: isLoading ? 'Konto wird erstellt' : 'Konto erstellen',
            child: FilledButton(
              onPressed: isLoading ? null : _submit,
              child:
                  isLoading
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                      : const Text('Konto erstellen'),
            ),
          ),
        ],
      ),
    );
  }
}
