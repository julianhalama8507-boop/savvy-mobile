import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../state/session_controller.dart';

/// Shown by [AppGate] whenever `sessionControllerProvider` resolves to
/// "unauthenticated". Deliberately minimal — a single email/password form
/// that toggles between login and register — this is a foundation for real
/// auth, not a polished onboarding-style screen; visual design is a
/// separate pass.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _displayNameController = TextEditingController();

  bool _isRegisterMode = false;
  String? _errorMessage;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _errorMessage = null);

    final notifier = ref.read(sessionControllerProvider.notifier);
    try {
      if (_isRegisterMode) {
        await notifier.register(
          email: _emailController.text.trim(),
          password: _passwordController.text,
          displayName: _displayNameController.text.trim(),
        );
      } else {
        await notifier.login(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      }
      // A failure surfaces through sessionControllerProvider's AsyncError
      // state (read below), not an exception here — session.login/register
      // uses AsyncValue.guard internally. Check the resulting state instead
      // of assuming success.
      final result = ref.read(sessionControllerProvider);
      if (result.hasError && mounted) {
        setState(() => _errorMessage = _describeError(result.error));
      }
    } catch (e) {
      if (mounted) setState(() => _errorMessage = _describeError(e));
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
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'POLAWARE',
                      style: Theme.of(context).textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _isRegisterMode ? 'Konto erstellen' : 'Anmelden',
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 32),
                    if (_isRegisterMode) ...[
                      TextFormField(
                        controller: _displayNameController,
                        decoration: const InputDecoration(labelText: 'Name'),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? 'Name erforderlich' : null,
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _emailController,
                      decoration: const InputDecoration(labelText: 'E-Mail'),
                      keyboardType: TextInputType.emailAddress,
                      validator: (v) =>
                          (v == null || !v.contains('@')) ? 'Gültige E-Mail eingeben' : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _passwordController,
                      decoration: const InputDecoration(labelText: 'Passwort'),
                      obscureText: true,
                      validator: (v) => (v == null || v.length < 8)
                          ? 'Mindestens 8 Zeichen'
                          : null,
                    ),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _errorMessage!,
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: isLoading ? null : _submit,
                      child: isLoading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_isRegisterMode ? 'Konto erstellen' : 'Anmelden'),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: isLoading
                          ? null
                          : () => setState(() {
                                _isRegisterMode = !_isRegisterMode;
                                _errorMessage = null;
                              }),
                      child: Text(
                        _isRegisterMode
                            ? 'Schon ein Konto? Anmelden'
                            : 'Neu hier? Konto erstellen',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
