import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../preauth/widgets/polar_auth_card.dart';
import '../state/session_controller.dart';

/// The returning-user, login-only return path for the POL-57 Phase 3/4
/// PreAuth flow (`PreAuthScreen`'s [PreAuthStage.existingLogin] stage).
///
/// Deliberately login-only: it used to also toggle into a legacy
/// registration form, which would have let a user bypass the new Cold
/// Open -> Name -> Account premium registration journey entirely. That
/// toggle is gone — `SessionController.register` is only ever called from
/// `AccountStepView` now.
///
/// POL-57 Phase 4: visually this is "Cold Open -> login mode of the same
/// system", not a separate old auth screen — its `Scaffold` is
/// transparent and it shares [PolarAuthCard] with [AuthCardShell], so it
/// renders over whichever `PolarBackground` its host (`PreAuthScreen`) is
/// already painting behind it, at the same `PolarWorldIntensity.quiet`
/// level as Name/Account.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.onBack});

  /// Returns to the Cold Open. Omit only for a standalone/legacy mount
  /// with no PreAuth flow to return to (no such mount exists in the app
  /// today — [AppGate] goes straight to `PreAuthScreen`).
  final VoidCallback? onBack;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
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
      await notifier.login(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
      // POL-57 Phase 3 safety pass: the widget may have been disposed
      // during the await — `ref` is only safe to use while still mounted,
      // so this must guard BEFORE the read, not just before the following
      // setState.
      if (!mounted) return;
      // A failure surfaces through sessionControllerProvider's AsyncError
      // state (read below), not an exception here — session.login uses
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
    return 'Anmeldung fehlgeschlagen: $error';
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = ref.watch(sessionControllerProvider).isLoading;

    return Scaffold(
      // See PolarAuthCard: the card owns keyboard insets.
      resizeToAvoidBottomInset: false,
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: PolarAuthCard(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.onBack != null) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Semantics(
                      button: true,
                      label: 'Zurück',
                      child: IconButton(
                        onPressed: isLoading ? null : widget.onBack,
                        icon: const Icon(Icons.arrow_back_rounded),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  'POLAWARE',
                  style: Theme.of(context).textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Anmelden',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                TextFormField(
                  controller: _emailController,
                  decoration: const InputDecoration(labelText: 'E-Mail'),
                  keyboardType: TextInputType.emailAddress,
                  enabled: !isLoading,
                  validator:
                      (v) =>
                          (v == null || !v.contains('@'))
                              ? 'Gültige E-Mail eingeben'
                              : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _passwordController,
                  decoration: const InputDecoration(labelText: 'Passwort'),
                  obscureText: true,
                  enabled: !isLoading,
                  validator:
                      (v) =>
                          (v == null || v.length < 8)
                              ? 'Mindestens 8 Zeichen'
                              : null,
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _errorMessage!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: isLoading ? null : _submit,
                  child:
                      isLoading
                          ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                          : const Text('Anmelden'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
