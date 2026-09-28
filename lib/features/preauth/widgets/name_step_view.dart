import 'package:flutter/material.dart';

import '../../../core/design/spacing.dart';

/// POL-57 Phase 3 — the focused Name step inside [AuthCardShell].
///
/// Purely local UI state: nothing is sent to the backend and no account is
/// created here. [onSubmit] only ever fires with a trimmed, non-empty
/// name — the exact string later becomes `SessionController.register`'s
/// `displayName`.
class NameStepView extends StatefulWidget {
  const NameStepView({
    super.key,
    required this.initialValue,
    required this.onBack,
    required this.onSubmit,
  });

  final String initialValue;

  /// Returns to the Cold Open.
  final VoidCallback onBack;

  /// Fires with the trimmed name once the user confirms a valid entry.
  final ValueChanged<String> onSubmit;

  @override
  State<NameStepView> createState() => _NameStepViewState();
}

class _NameStepViewState extends State<NameStepView> {
  static const int _maxLength = 60;

  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  late final FocusNode _focusNode = FocusNode();
  bool _submitAttempted = false;

  bool get _isValid => _controller.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submit() {
    setState(() => _submitAttempted = true);
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;
    widget.onSubmit(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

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
              onPressed: widget.onBack,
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
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.words,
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
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: Spacing.xl),
        FilledButton(
          onPressed: _isValid ? _submit : null,
          child: const Text('Weiter'),
        ),
      ],
    );
  }
}
