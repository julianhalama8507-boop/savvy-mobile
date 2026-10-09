import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../../../core/theme/app_colors.dart';
import '../../household/state/household_controller.dart';
import '../../finance/models/finance_models.dart';
import '../data/receipt_image_policy.dart';
import '../models/purchase_draft.dart';
import '../state/purchase_draft_controller.dart';
import 'barcode_capture_flow.dart';
import 'purchase_line_edit_sheet.dart';
import 'purchase_success_view.dart';
import 'reconciliation_dialogs.dart';

/// Confirms the draft and - only when the backend could not tell on its own
/// whether (or how) the receipt belongs to a purchase that already exists -
/// asks the user and confirms again with the answer. Each answer is the user's
/// own; closing a question confirms nothing.
Future<void> confirmPurchaseWithReconciliation(
  BuildContext context,
  WidgetRef ref,
) async {
  final controller = ref.read(purchaseDraftControllerProvider.notifier);
  await controller.confirm();
  // At most: which purchase? -> which lines? (a bounded number of rounds, so a
  // misbehaving server can never keep the user in a loop).
  for (var round = 0; round < 4; round++) {
    if (!context.mounted) return;
    final question =
        ref.read(purchaseDraftControllerProvider).reconciliationQuestion;
    if (question == null) return;
    switch (question) {
      case PurchaseChoiceQuestion():
        final answer = await showPurchaseChoiceDialog(context, question);
        if (answer == null) {
          controller.dismissReconciliationQuestion();
          return;
        }
        await controller.answerPurchaseChoice(answer.purchaseId);
      case LineMappingQuestion():
        final answers = await showLineMappingDialog(context, question);
        if (answers == null) {
          controller.dismissReconciliationQuestion();
          return;
        }
        await controller.answerLineMapping(question, answers);
    }
  }
}

/// SPEC-024 — the ONE "Capture Purchase" screen. Starts empty with the
/// three input methods (receipt photo / barcode / manual); as lines
/// accumulate from any of them, the same screen becomes the shared Draft
/// Review; on confirmation it becomes the success summary. One screen, one
/// Draft, one eventual call to the canonical `POST /purchases/{ws}` —
/// never three separate purchase experiences.
class PurchaseCaptureScreen extends ConsumerStatefulWidget {
  /// [initialPhoto] opens the camera/gallery immediately (the global capture
  /// zone's "photo" entry); `null` shows the method chooser as before.
  ///
  /// [reconcileWithPurchaseId]: this capture is the receipt of a shopping trip
  /// that was just finished - it enriches THAT purchase instead of becoming a
  /// second one.
  const PurchaseCaptureScreen({
    super.key,
    this.initialPhoto,
    this.reconcileWithPurchaseId,
  });

  final ImageSource? initialPhoto;
  final String? reconcileWithPurchaseId;

  @override
  ConsumerState<PurchaseCaptureScreen> createState() =>
      _PurchaseCaptureScreenState();
}

class _PurchaseCaptureScreenState extends ConsumerState<PurchaseCaptureScreen> {
  @override
  void initState() {
    super.initState();
    // SPEC-028: fires once per Capture Purchase screen entry.
    analytics.capture(const PurchaseCaptureStarted());
    final initial = widget.initialPhoto;
    final reconcile = widget.reconcileWithPurchaseId;
    if (initial != null || reconcile != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (reconcile != null) {
          ref
              .read(purchaseDraftControllerProvider.notifier)
              .reconcileWithPurchase(reconcile);
        }
        if (initial != null) _pickReceipt(initial);
      });
    }
  }

  /// SPEC-028: the barcode/manual entry points have no repository call of
  /// their own to instrument — this is the narrowest reliable boundary for
  /// a pure UI method-selection choice.
  void _selectMethodThen(CaptureMethod method, VoidCallback action) {
    analytics.capture(CaptureMethodSelected(method));
    action();
  }

  Future<void> _pickReceipt(ImageSource source) async {
    analytics.capture(const CaptureMethodSelected(CaptureMethod.receipt));
    // One extraction at a time: a second tap while the first is running is a
    // duplicate submission, not a new photo.
    if (ref.read(purchaseDraftControllerProvider).receiptStatus ==
        ReceiptExtractionStatus.loading) {
      return;
    }
    final PickedReceiptImage? picked;
    try {
      // Bounded to 2400 px, re-encoded upright at JPEG 90 by the plugin.
      picked = await ref.read(receiptImagePickerProvider).pick(source);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kamera/Galerie nicht verfügbar.')),
      );
      return;
    }
    if (picked == null || !mounted) return;
    final info = inspectReceiptImage(picked.bytes);
    if (info.issue != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(receiptIssueMessage(info.issue!))));
      return;
    }
    await ref
        .read(purchaseDraftControllerProvider.notifier)
        .startReceiptExtraction(
          bytes: picked.bytes,
          filename: picked.filename,
          contentType: info.mimeType ?? picked.mimeType,
        );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(purchaseDraftControllerProvider);

    if (state.confirmResult != null) {
      return PurchaseSuccessView(
        result: state.confirmResult!,
        onDone: () {
          ref
              .read(purchaseDraftControllerProvider.notifier)
              .resetForNewCapture();
          Navigator.of(context).pop();
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Einkauf erfassen')),
      body: SafeArea(
        child:
            state.draft.lines.isEmpty
                ? _EmptyState(
                  receiptStatus: state.receiptStatus,
                  receiptMessage: state.receiptMessage,
                  onPhotoCamera: () => _pickReceipt(ImageSource.camera),
                  onPhotoGallery: () => _pickReceipt(ImageSource.gallery),
                  onBarcode:
                      () => _selectMethodThen(
                        CaptureMethod.barcode,
                        () => startBarcodeCaptureFlow(context),
                      ),
                  onManual:
                      () => _selectMethodThen(
                        CaptureMethod.manual,
                        () => showManualLineSheet(context),
                      ),
                )
                : _DraftReviewBody(
                  onAddBarcode:
                      () => _selectMethodThen(
                        CaptureMethod.barcode,
                        () => startBarcodeCaptureFlow(context),
                      ),
                  onAddManual:
                      () => _selectMethodThen(
                        CaptureMethod.manual,
                        () => showManualLineSheet(context),
                      ),
                  onAddReceipt: () => _pickReceipt(ImageSource.camera),
                ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.receiptStatus,
    required this.receiptMessage,
    required this.onPhotoCamera,
    required this.onPhotoGallery,
    required this.onBarcode,
    required this.onManual,
  });

  final ReceiptExtractionStatus receiptStatus;
  final String? receiptMessage;
  final VoidCallback onPhotoCamera;
  final VoidCallback onPhotoGallery;
  final VoidCallback onBarcode;
  final VoidCallback onManual;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loading = receiptStatus == ReceiptExtractionStatus.loading;
    final degraded =
        receiptStatus == ReceiptExtractionStatus.unavailable ||
        receiptStatus == ReceiptExtractionStatus.error;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                gradient: AppColors.accentGradient,
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(
                Icons.receipt_long_rounded,
                color: Colors.white,
                size: 32,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Einkauf erfassen',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Zeig POLAWARE deinen Einkauf einmal — Küche, Einkaufsliste und Finanzen '
              'stimmen danach automatisch.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 28),
            if (loading) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(
                'Kassenbon wird erkannt …',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
            ] else ...[
              if (degraded && receiptMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        color: AppColors.warning,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$receiptMessage Nutze stattdessen Barcode oder manuelle Eingabe.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
              FilledButton.icon(
                onPressed: onPhotoCamera,
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Kassenbon fotografieren'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: onPhotoGallery,
                child: const Text('Aus Galerie wählen'),
              ),
              const SizedBox(height: 16),
            ],
            OutlinedButton.icon(
              onPressed: onBarcode,
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('Barcode scannen'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onManual,
              icon: const Icon(Icons.edit_note_rounded),
              label: const Text('Manuell erfassen'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DraftReviewBody extends ConsumerWidget {
  const _DraftReviewBody({
    required this.onAddBarcode,
    required this.onAddManual,
    required this.onAddReceipt,
  });

  final VoidCallback onAddBarcode;
  final VoidCallback onAddManual;
  final VoidCallback onAddReceipt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(purchaseDraftControllerProvider);
    final draft = state.draft;
    final theme = Theme.of(context);

    final ready =
        draft.lines.where((l) => !l.isExcluded && !l.needsReview).toList();
    final needsReview =
        draft.lines.where((l) => !l.isExcluded && l.needsReview).toList();
    final excluded = draft.lines.where((l) => l.isExcluded).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  needsReview.isEmpty
                      ? '${draft.includedLines.length} Artikel erfasst'
                      : '${draft.includedLines.length} Artikel erfasst · ${needsReview.length} brauchen dich',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.add_circle_outline_rounded),
                tooltip: 'Weiteren Artikel hinzufügen',
                onSelected: (value) {
                  switch (value) {
                    case 'receipt':
                      onAddReceipt();
                    case 'barcode':
                      onAddBarcode();
                    case 'manual':
                      onAddManual();
                  }
                },
                itemBuilder:
                    (context) => const [
                      PopupMenuItem(
                        value: 'receipt',
                        child: Text('Weiteren Kassenbon fotografieren'),
                      ),
                      PopupMenuItem(
                        value: 'barcode',
                        child: Text('Barcode scannen'),
                      ),
                      PopupMenuItem(
                        value: 'manual',
                        child: Text('Manuell hinzufügen'),
                      ),
                    ],
              ),
            ],
          ),
        ),
        if (state.receiptStatus == ReceiptExtractionStatus.loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            children: [
              if (needsReview.isNotEmpty) ...[
                _SectionHeader('BRAUCHEN DEINE BESTÄTIGUNG'),
                for (final line in needsReview) _DraftLineTile(line: line),
                const SizedBox(height: 12),
              ],
              if (ready.isNotEmpty) ...[
                _SectionHeader('BEREIT'),
                for (final line in ready) _DraftLineTile(line: line),
                const SizedBox(height: 12),
              ],
              if (excluded.isNotEmpty) ...[
                _SectionHeader('AUSGESCHLOSSEN'),
                for (final line in excluded) _DraftLineTile(line: line),
                const SizedBox(height: 12),
              ],
              const _FinanceSection(),
              if (state.submitError != null) ...[
                const SizedBox(height: 12),
                Text(
                  state.submitError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: FilledButton.icon(
              key: const Key('purchase-confirm-button'),
              onPressed:
                  draft.canConfirm && !state.isSubmitting
                      ? () => confirmPurchaseWithReconciliation(context, ref)
                      : null,
              icon:
                  state.isSubmitting
                      ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                      : const Icon(Icons.check_circle_rounded),
              label: Text(
                state.isSubmitting
                    ? 'Wird bestätigt …'
                    : draft.includedLines.isEmpty
                    ? 'Kauf bestätigen'
                    : 'Kauf bestätigen (${draft.includedLines.length})',
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: AppColors.textMuted,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _DraftLineTile extends ConsumerWidget {
  const _DraftLineTile({required this.line});

  final PurchaseDraftLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subtitleParts = <String>[];
    if (line.hasPackageSize) {
      // "2 × 500 g" (→ 1000 g) - or an honest "Anzahl fehlt" while the
      // number of packages is still unconfirmed.
      final size =
          '${_formatAmount(line.packageSizeAmount!)} ${line.packageSizeUnit}';
      subtitleParts.add(
        line.packageCount == null
            ? 'Packung $size · Anzahl fehlt'
            : '${line.packageCount} × $size'
                '${line.amount != null ? ' (= ${_formatAmount(line.amount!)} ${line.unit})' : ''}',
      );
    } else if (line.amount != null && line.unit != null) {
      subtitleParts.add('${_formatAmount(line.amount!)} ${line.unit}');
    }
    if (line.lineTotal != null) {
      subtitleParts.add('${line.lineTotal!.toStringAsFixed(2)} €');
    }
    if (line.expirationDate != null && !line.isExcluded) {
      subtitleParts.add(
        line.expirationIsEstimate
            ? 'Haltbar ca. ${formatDayMonth(line.expirationDate!)} (geschätzt)'
            : 'Haltbar bis ${formatDayMonth(line.expirationDate!)}',
      );
    }
    if (line.memorySource != null && !line.isExcluded) {
      // Shared knowledge is named as such - it is a suggestion to check, not
      // something this user confirmed before.
      subtitleParts.add(
        line.memorySource == 'global_alias'
            ? 'Vorschlag: von anderen bestätigt'
            : 'aus deiner Erinnerung',
      );
    }
    if (line.isExcluded) {
      subtitleParts.add(line.exclusionReason ?? 'ausgeschlossen');
    } else if (line.needsReview) {
      subtitleParts.add('fehlende Angaben');
    }

    final suggestions =
        line.isExcluded ? const <String>[] : line.nameSuggestions;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: line.isExcluded ? AppColors.surface.withValues(alpha: 0.6) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _lineTile(context, ref, subtitleParts),
          if (suggestions.isNotEmpty)
            Padding(
              key: Key('purchase-line-suggestions-${line.id}'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Andere haben hier Unterschiedliches bestätigt – was ist es?',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final name in suggestions)
                        ActionChip(
                          label: Text(name),
                          // The pick is the user's explicit choice; it clears
                          // the other candidates (see copyWith).
                          onPressed:
                              () => ref
                                  .read(
                                    purchaseDraftControllerProvider.notifier,
                                  )
                                  .updateLine(
                                    line.id,
                                    (l) => l.copyWith(itemName: name),
                                  ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _lineTile(
    BuildContext context,
    WidgetRef ref,
    List<String> subtitleParts,
  ) {
    return ListTile(
        onTap: () => showEditLineSheet(context, line),
        title: Text(
          (line.itemName?.trim().isNotEmpty ?? false)
              ? line.itemName!
              : (line.rawText ?? 'Unbekannter Artikel'),
          style: line.isExcluded ? TextStyle(color: AppColors.textMuted) : null,
        ),
        subtitle:
            subtitleParts.isEmpty ? null : Text(subtitleParts.join(' · ')),
        leading: Icon(
          switch (line.source) {
            PurchaseLineSource.receipt => Icons.receipt_long_rounded,
            PurchaseLineSource.barcode => Icons.qr_code_rounded,
            PurchaseLineSource.manual => Icons.edit_note_rounded,
          },
          color:
              line.needsReview && !line.isExcluded
                  ? AppColors.warning
                  : AppColors.textMuted,
        ),
        trailing: IconButton(
          icon: Icon(
            line.isExcluded ? Icons.undo_rounded : Icons.close_rounded,
          ),
          tooltip: line.isExcluded ? 'Wieder aufnehmen' : 'Ausschließen',
          onPressed: () {
            HapticFeedback.selectionClick();
            ref
                .read(purchaseDraftControllerProvider.notifier)
                .setLineIncluded(line.id, line.isExcluded);
          },
        ),
    );
  }

  String _formatAmount(double amount) =>
      amount == amount.roundToDouble()
          ? amount.toInt().toString()
          : amount.toString();
}

class _FinanceSection extends ConsumerWidget {
  const _FinanceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(purchaseDraftControllerProvider).draft;
    final household = ref.watch(householdSnapshotProvider);
    final theme = Theme.of(context);

    if (!draft.hasConfirmableFoodTotal) {
      return const SizedBox.shrink();
    }

    return Card(
      margin: const EdgeInsets.only(top: 4),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Als Lebensmittelausgabe buchen',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Switch(
                  value: draft.financeOptIn,
                  onChanged:
                      (v) => ref
                          .read(purchaseDraftControllerProvider.notifier)
                          .setFinanceOptIn(v),
                ),
              ],
            ),
            Text(
              'Nur bestätigte Lebensmittel-Positionen mit bekanntem Preis zählen.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            if (draft.financeOptIn && household.isShared) ...[
              const SizedBox(height: 14),
              Text('MIT WEM TEILEN?', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final member in household.activeMembers)
                    _FinancePill(
                      label: member.isMe ? 'Ich' : member.name,
                      selected:
                          draft.financeSplit is EqualSplitInput &&
                          (draft.financeSplit as EqualSplitInput)
                              .participantMemberIds
                              .contains(member.id),
                      onTap: () {
                        final current = draft.financeSplit;
                        final ids =
                            current is EqualSplitInput
                                ? {...current.participantMemberIds}
                                : <String>{};
                        if (ids.contains(member.id)) {
                          ids.remove(member.id);
                        } else {
                          ids.add(member.id);
                        }
                        ref
                            .read(purchaseDraftControllerProvider.notifier)
                            .setFinanceSplit(
                              split:
                                  ids.isEmpty
                                      ? null
                                      : EqualSplitInput(ids.toList()),
                            );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                draft.financeSplit == null
                    ? 'Nur für dich — keine Aufteilung, keine Schulden.'
                    : 'Gleichmäßig geteilt.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FinancePill extends StatelessWidget {
  const _FinancePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color:
              selected
                  ? AppColors.primaryAccent.withValues(alpha: 0.18)
                  : AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AppColors.primaryAccent : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? AppColors.primaryAccent : AppColors.textPrimary,
          ),
        ),
      ),
    );
  }
}
