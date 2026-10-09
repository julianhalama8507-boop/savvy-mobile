import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/spacing.dart';
import '../../../core/network/api_exception.dart';
import '../../auth/state/session_controller.dart';

/// POL-57 — the Name step inside [AuthCardShell]: the LAST pre-auth step,
/// after the account credentials.
///
/// Performs the ONE canonical `SessionController.register(...)` call (never
/// `AuthRepository` directly) once every required field exists: the
/// credentials collected by the Account step ([email]/[password]) plus the
/// trimmed name entered here. It performs no navigation of its own — on
/// success `sessionControllerProvider` resolves to a non-null session and
/// [AppGate] rebuilds past PreAuth. A failure stays on this step with the
/// inline error; the user's input (including the name) is preserved, and
/// [onBack] hands the current name back so returning to the Account step
/// to fix the e-mail never loses it.
class NameStepView extends ConsumerStatefulWidget {
  const NameStepView({
    super.key,
    required this.initialName,
    required this.email,
    required this.password,
    required this.onBack,
    this.autofocus = !kIsWeb,
  });

  final String initialName;
  final String email;
  final String password;

  /// Returns to the Account step, passing the name typed so far.
  final ValueChanged<String> onBack;

  /// Whether to summon the keyboard on entry. Off on Web: an automatic
  /// keyboard on iOS Safari moves the visual viewport while the step is
  /// still animating in.
  final bool autofocus;

  @override
  ConsumerState<NameStepView> createState() => _NameStepViewState();
}

class _NameStepViewState extends ConsumerState<NameStepView> {
  static const int _maxLength = 60;

  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );
  late final FocusNode _focusNode = FocusNode();
  bool _submitAttempted = false;
  String? _errorMessage;

  bool get _isValid => _controller.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _submitAttempted = true;
      _errorMessage = null;
    });
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;

    final notifier = ref.read(sessionControllerProvider.notifier);
    try {
      await notifier.register(
        email: widget.email,
        password: widget.password,
        displayName: trimmed,
      );
      // The widget may have been disposed during the await (a success
      // swaps AppGate's subtree out from under it) — `ref` is only safe
      // while mounted.
      if (!mounted) return;
      // A failure surfaces through sessionControllerProvider's AsyncError
      // state (register() uses AsyncValue.guard), not an exception here.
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            button: true,
            label: 'Zurück',
            child: IconButton(
              onPressed:
                  isLoading ? null : () => widget.onBack(_controller.text),
              icon: const Icon(Icons.arrow_back_rounded),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            ),
          ),
        ),
        const SizedBox(height: Spacing.sm),
        Text(
          'Wie dürfen wir dich nennen?',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: Spacing.xl),
        TextField(
          controller: _controller,
          focusNode: _focusNode,
          maxLength: _maxLength,
          enabled: !isLoading,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.words,
          autofillHints: const [AutofillHints.givenName],
          buildCounter:
              (
                context, {
                required currentLength,
                required isFocused,
                required maxLength,
              }) => null,
          decoration: InputDecoration(
            labelText: 'Dein Name',
            errorText:
                _submitAttempted && !_isValid
                    ? 'Bitte gib deinen Namen ein'
                    : null,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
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
          enabled: !isLoading && _isValid,
          label: isLoading ? 'Konto wird erstellt' : 'Konto erstellen',
          child: FilledButton(
            onPressed: (_isValid && !isLoading) ? _submit : null,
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
    );
  }
}
