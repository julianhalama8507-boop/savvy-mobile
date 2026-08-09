import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../models/inventory_models.dart';
import '../state/inventory_controller.dart';

/// Opens the AI Recipe Generator modal bottom sheet (SPEC-003.1 framing of
/// the former Kitchen Audit; voice/text input, same `/ai/{ws}/chat` wire).
Future<void> showKitchenAuditSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const KitchenAuditSheet(),
  );
}

/// AI Recipe Generator ("Scan Fridge") — a text input (voice transcription
/// plugs in later) wired to `POST /ai/{ws}/chat`. The deterministic backend
/// orchestrator answers immediately, even without an LLM API key.
class KitchenAuditSheet extends ConsumerStatefulWidget {
  const KitchenAuditSheet({super.key});

  @override
  ConsumerState<KitchenAuditSheet> createState() => _KitchenAuditSheetState();
}

class _KitchenAuditSheetState extends ConsumerState<KitchenAuditSheet> {
  final TextEditingController _input = TextEditingController();
  bool _sending = false;
  KitchenAuditReply? _reply;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final message = _input.text.trim();
    if (message.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final reply = await ref
          .read(inventoryControllerProvider.notifier)
          .runAudit(message);
      if (!mounted) return;
      setState(() => _reply = reply);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Audit konnte nicht gesendet werden.';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: AppColors.accentGradient,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.auto_awesome_rounded,
                    color: Colors.white, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('AI Recipe Generator',
                        style: theme.textTheme.titleLarge),
                    Text(
                      'Zero-Waste: ein Gericht aus deinen ablaufenden Zutaten.',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _input,
            minLines: 2,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              hintText: '„Zaubere etwas aus Quark, Spinat und den Eiern …“',
              prefixIcon: Icon(Icons.mic_none_rounded,
                  color: AppColors.textMuted),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _sending ? null : _submit,
            icon: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.send_rounded),
            label: Text(_sending ? 'Rezept wird generiert …' : 'Rezept generieren'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.error),
            ),
          ],
          if (_reply != null) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _reply!.isAi
                            ? Icons.auto_awesome_rounded
                            : Icons.functions_rounded,
                        size: 14,
                        color: _reply!.isAi
                            ? AppColors.secondaryAccent
                            : AppColors.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _reply!.isAi
                              ? 'AI GATEWAY · ${(_reply!.model ?? '').toUpperCase()}'
                              : 'SAVVY ENGINE (DETERMINISTISCH)',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: _reply!.isAi
                                ? AppColors.secondaryAccent
                                : AppColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(_reply!.reply, style: theme.textTheme.bodyMedium),
                  // Why the local engine answered. Without this the sheet
                  // silently said "SAVVY (LOCAL)" forever and there was no
                  // way to tell an unconfigured gateway from a broken one.
                  if (_reply!.gatewayDisabled) ...[
                    const SizedBox(height: 10),
                    Text(
                      'AI Gateway ist serverseitig deaktiviert '
                      '(OPENAI_API_KEY nicht gesetzt) — es antwortet die '
                      'deterministische Engine.',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted),
                    ),
                  ] else if (_reply!.degraded) ...[
                    const SizedBox(height: 10),
                    Text(
                      'AI Gateway nicht erreichbar '
                      '(${_reply!.errorCode ?? 'unbekannt'}) — Antwort aus '
                      'der deterministischen Engine.',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.warning),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
