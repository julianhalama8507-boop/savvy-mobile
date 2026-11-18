import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../auth/state/session_controller.dart';
import '../../finance/models/finance_models.dart';
import '../../household/models/household_models.dart';
import '../data/purchases_repository.dart';
import '../models/purchase_draft.dart';

/// The lifecycle of the current receipt-photo attempt, if any. Independent
/// of [PurchaseDraftState.isSubmitting] — a receipt can be re-attempted
/// (or the user can fall back to barcode/manual) without ever touching
/// final confirmation.
enum ReceiptExtractionStatus { idle, loading, ok, unavailable, error }

class PurchaseDraftState {
  const PurchaseDraftState({
    required this.draft,
    this.receiptStatus = ReceiptExtractionStatus.idle,
    this.receiptMessage,
    this.isSubmitting = false,
    this.submitError,
    this.confirmResult,
    this.reconciliationQuestion,
  });

  /// Build 3 closure: the backend could not tell on its own whether (or how)
  /// this receipt belongs to a purchase that already exists, and wrote
  /// NOTHING. The review asks the user; the answer is sent with the same
  /// confirmation. `null` = nothing to ask.
  final ReconciliationQuestion? reconciliationQuestion;

  final PurchaseDraft draft;
  final ReceiptExtractionStatus receiptStatus;

  /// Human-readable degraded/unavailable/error explanation — never set
  /// alongside a fabricated result; see [ReceiptExtractionStatus].
  final String? receiptMessage;

  final bool isSubmitting;
  final String? submitError;

  /// Set once `confirm()` succeeds — the Draft Review screen navigates to
  /// the success summary when this becomes non-null.
  final PurchaseConfirmResult? confirmResult;

  PurchaseDraftState copyWith({
    PurchaseDraft? draft,
    ReceiptExtractionStatus? receiptStatus,
    String? receiptMessage,
    bool clearReceiptMessage = false,
    bool? isSubmitting,
    String? submitError,
    bool clearSubmitError = false,
    PurchaseConfirmResult? confirmResult,
    ReconciliationQuestion? reconciliationQuestion,
    bool clearReconciliationQuestion = false,
  }) => PurchaseDraftState(
    draft: draft ?? this.draft,
    receiptStatus: receiptStatus ?? this.receiptStatus,
    receiptMessage:
        clearReceiptMessage ? null : (receiptMessage ?? this.receiptMessage),
    isSubmitting: isSubmitting ?? this.isSubmitting,
    submitError: clearSubmitError ? null : (submitError ?? this.submitError),
    confirmResult: confirmResult ?? this.confirmResult,
    reconciliationQuestion:
        clearReconciliationQuestion
            ? null
            : (reconciliationQuestion ?? this.reconciliationQuestion),
  );
}

/// Owns the ONE in-progress Purchase Draft — receipt photo, barcode scan,
/// and manual entry all mutate the same [PurchaseDraft] here, and only
/// [confirm] ever calls the backend's canonical `POST /purchases/{ws}`
/// (SPEC-024's "one coherent Capture Purchase experience" invariant).
///
/// Nothing here is persisted server-side — this controller (and its state)
/// IS the draft. Losing it (app kill, navigating away without confirming)
/// simply loses the in-progress candidate, never any real business truth.
class PurchaseDraftController extends AutoDisposeNotifier<PurchaseDraftState> {
  @override
  PurchaseDraftState build() => PurchaseDraftState(
    draft: PurchaseDraft(
      lines: const [],
      idempotencyKey: generateIdempotencyKey(),
    ),
  );

  /// Any mutation that changes what a confirmation would actually submit
  /// must invalidate the current idempotency key — a stale key reused
  /// against materially different content would either replay the WRONG
  /// confirmation (if the backend's fingerprint happened to match, which it
  /// structurally cannot for genuinely different content) or, safely, hit
  /// the backend's fingerprint-mismatch 409 instead of silently doing
  /// nothing. Regenerating aggressively on every edit is the simplest way
  /// to guarantee a retry-without-edit reuses the key while an
  /// edit-then-retry never accidentally does.
  void _touchAfterEdit(PurchaseDraft next) {
    state = state.copyWith(
      draft: next.copyWith(idempotencyKey: generateIdempotencyKey()),
      clearSubmitError: true,
    );
  }

  // ---------------------------------------------------------------------
  // Receipt photo
  // ---------------------------------------------------------------------

  Future<void> startReceiptExtraction({
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    // A duplicate submission while one extraction is in flight is ignored
    // (never a second provider call for the same user action).
    if (state.receiptStatus == ReceiptExtractionStatus.loading) return;
    state = state.copyWith(
      receiptStatus: ReceiptExtractionStatus.loading,
      clearReceiptMessage: true,
    );
    try {
      final workspaceId = ref.read(activeWorkspaceIdProvider);
      final result = await ref
          .read(purchasesRepositoryProvider)
          .extractReceiptDraft(
            workspaceId,
            bytes: bytes,
            filename: filename,
            contentType: contentType,
          );

      var newLines = [
        for (final candidate in result.lines)
          candidate.toDraftLine(generateIdempotencyKey()),
      ];
      newLines = await _prefillFromMemory(
        workspaceId,
        state.draft.merchant ?? result.merchant,
        newLines,
      );

      final next = state.draft.copyWith(
        lines: [...state.draft.lines, ...newLines],
        merchant: state.draft.merchant ?? result.merchant,
        occurredAtHint: state.draft.occurredAtHint ?? result.occurredAtHint,
        idempotencyKey: generateIdempotencyKey(),
      );

      state = state.copyWith(
        draft: next,
        receiptStatus:
            result.isUnavailable
                ? ReceiptExtractionStatus.unavailable
                : ReceiptExtractionStatus.ok,
        receiptMessage:
            result.isUnavailable
                ? _messageForGatewayCode(result.errorCode)
                : null,
        clearReceiptMessage: !result.isUnavailable,
      );
      if (result.isUnavailable) {
        // SPEC-028 hardening: a degraded gateway response is a real
        // receipt-extraction failure — undercounting it against
        // purchase_capture_started was the original metric bug this fixes.
        analytics.capture(
          CaptureFailed.forReceiptExtraction(
            gatewayErrorCode: result.errorCode,
          ),
        );
      } else if (newLines.isNotEmpty) {
        // Only when extraction actually produced at least one reviewable
        // line does a draft become "ready".
        analytics.capture(const CaptureDraftReady());
      }
    } on ApiException catch (e) {
      state = state.copyWith(
        receiptStatus:
            e.isConflict || e.isRateLimited
                ? ReceiptExtractionStatus.unavailable
                : ReceiptExtractionStatus.error,
        receiptMessage:
            e.errorCode != null
                ? _messageForGatewayCode(e.errorCode)
                : e.message,
      );
      analytics.capture(CaptureFailed.forReceiptExtraction(error: e));
    } catch (e) {
      state = state.copyWith(
        receiptStatus: ReceiptExtractionStatus.error,
        receiptMessage: 'Kassenbon konnte nicht verarbeitet werden.',
      );
      analytics.capture(CaptureFailed.forReceiptExtraction(error: e));
    }
  }

  /// Best-effort prefill from the workspace's confirmed receipt memory and
  /// the expiry estimator. It only ever PRE-FILLS editable review fields: if
  /// the lookup fails the receipt is still fully reviewable (unprefilled),
  /// so this deliberately never blocks or fails the extraction.
  Future<List<PurchaseDraftLine>> _prefillFromMemory(
    String workspaceId,
    String? merchant,
    List<PurchaseDraftLine> lines,
  ) async {
    final eligible = [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].kind != PurchaseLineKind.excluded &&
            (lines[i].receiptLabel?.isNotEmpty ?? false))
          i,
    ];
    if (eligible.isEmpty) return lines;
    try {
      final hits = await ref
          .read(purchasesRepositoryProvider)
          .lookupReceiptMemory(
            workspaceId,
            merchant: merchant,
            lines: [for (final i in eligible) lines[i]],
          );
      if (hits.length != eligible.length) return lines;
      final out = [...lines];
      for (var k = 0; k < eligible.length; k++) {
        out[eligible[k]] = applyReceiptMemory(lines[eligible[k]], hits[k]);
      }
      return out;
    } on ApiException {
      return lines;
    }
  }

  String _messageForGatewayCode(String? code) => switch (code) {
    'ai_disabled' => 'Beleg-Erkennung ist derzeit nicht verfügbar.',
    'ai_timeout' => 'Beleg-Erkennung hat zu lange gedauert.',
    'ai_provider_error' => 'Beleg-Erkennung ist gerade nicht erreichbar.',
    'ai_busy' => 'Eine Erkennung läuft bereits — bitte kurz warten.',
    'ai_debounced' => 'Zu schnell hintereinander — bitte kurz warten.',
    'ai_rate_limited' => 'Limit für Beleg-Erkennungen erreicht.',
    _ => 'Beleg-Erkennung ist gerade nicht verfügbar.',
  };

  // ---------------------------------------------------------------------
  // Barcode
  // ---------------------------------------------------------------------

  /// Adds one scanned line, or — when the SAME barcode+unit is already an
  /// included line in this draft — increases that line's amount instead of
  /// creating a duplicate ("scanning the same product again"). A combined
  /// total price is only kept when BOTH contributing scans had a known
  /// price; otherwise the combined total honestly reverts to unknown
  /// rather than silently dropping one scan's price.
  void addOrIncrementBarcodeLine({
    required String itemName,
    required double amount,
    required String unit,
    double? lineTotal,
    String? barcode,
    bool? isFood,
    ItemOwnership ownership = const ItemOwnership(),
  }) {
    final lines = [...state.draft.lines];
    final idx =
        barcode == null
            ? -1
            : lines.indexWhere(
              (l) =>
                  l.source == PurchaseLineSource.barcode &&
                  l.barcode == barcode &&
                  l.unit == unit &&
                  !l.isExcluded,
            );

    if (idx != -1) {
      final existing = lines[idx];
      final combinedTotal =
          existing.lineTotal != null && lineTotal != null
              ? existing.lineTotal! + lineTotal
              : null;
      lines[idx] = existing.copyWith(
        amount: (existing.amount ?? 0) + amount,
        lineTotal: combinedTotal,
        clearLineTotal: combinedTotal == null,
      );
    } else {
      lines.add(
        PurchaseDraftLine(
          id: generateIdempotencyKey(),
          source: PurchaseLineSource.barcode,
          itemName: itemName,
          amount: amount,
          unit: unit,
          lineTotal: lineTotal,
          barcode: barcode,
          isFood: isFood,
          ownership: ownership,
          kind: PurchaseLineKind.product,
          confidence: PurchaseLineConfidence.unknown,
        ),
      );
    }
    _touchAfterEdit(state.draft.copyWith(lines: lines));
  }

  // ---------------------------------------------------------------------
  // Manual entry
  // ---------------------------------------------------------------------

  void addManualLine({
    required String itemName,
    required double amount,
    required String unit,
    double? lineTotal,
    String? barcode,
    bool? isFood,
    String? storageLocation,
    bool? isMealPrep,
    ItemOwnership ownership = const ItemOwnership(),
    int? fulfillsShoppingListItemId,
    String? fulfillsShoppingNeedId,
    int? packageCount,
    double? packageSizeAmount,
    String? packageSizeUnit,
    DateTime? expirationDate,
  }) {
    final line = PurchaseDraftLine(
      id: generateIdempotencyKey(),
      source: PurchaseLineSource.manual,
      itemName: itemName,
      amount: amount,
      unit: unit,
      packageCount: packageCount,
      packageSizeAmount: packageSizeAmount,
      packageSizeUnit: packageSizeUnit,
      lineTotal: lineTotal,
      barcode: barcode,
      isFood: isFood,
      storageLocation: storageLocation,
      isMealPrep: isMealPrep,
      ownership: ownership,
      fulfillsShoppingListItemId: fulfillsShoppingListItemId,
      fulfillsShoppingNeedId: fulfillsShoppingNeedId,
      expirationDate: expirationDate,
      kind: PurchaseLineKind.product,
      confidence: PurchaseLineConfidence.unknown,
    );
    _touchAfterEdit(state.draft.copyWith(lines: [...state.draft.lines, line]));
  }

  // ---------------------------------------------------------------------
  // Shared line editing (used by the Draft Review screen's edit sheet,
  // regardless of the line's original source — resolving a receipt
  // needs-review line uses the exact same path as editing a manual one).
  // ---------------------------------------------------------------------

  void updateLine(
    String id,
    PurchaseDraftLine Function(PurchaseDraftLine) update,
  ) {
    final lines = [
      for (final l in state.draft.lines) l.id == id ? update(l) : l,
    ];
    _touchAfterEdit(state.draft.copyWith(lines: lines));
  }

  /// The user's explicit include/exclude override — never a silent
  /// reclassification (see [PurchaseDraftLine.userInclusionOverride]).
  void setLineIncluded(String id, bool included) {
    updateLine(id, (l) => l.copyWith(userInclusionOverride: included));
  }

  void removeLine(String id) {
    _touchAfterEdit(
      state.draft.copyWith(
        lines: state.draft.lines.where((l) => l.id != id).toList(),
      ),
    );
  }

  void setMerchant(String? merchant) {
    final trimmed = merchant?.trim();
    _touchAfterEdit(
      state.draft.copyWith(
        merchant: trimmed,
        clearMerchant: trimmed == null || trimmed.isEmpty,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Finance opt-in (confirmed-fact-only — see PurchaseDraft.hasConfirmableFoodTotal)
  // ---------------------------------------------------------------------

  void setFinanceOptIn(bool optIn) {
    _touchAfterEdit(state.draft.copyWith(financeOptIn: optIn));
  }

  void setFinanceSplit({ExpenseSplitInput? split, String? payerMemberId}) {
    _touchAfterEdit(
      state.draft.copyWith(
        financeSplit: split,
        clearFinanceSplit: split == null,
        financePayerMemberId: payerMemberId,
        clearFinancePayerMemberId: payerMemberId == null,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Final confirmation — the ONLY call site in this whole feature that
  // invokes the canonical `POST /purchases/{workspace_id}`.
  // ---------------------------------------------------------------------

  /// This capture belongs to a purchase that already exists - set right after a
  /// finished shopping trip ("Bon scannen"), before anything is captured. The
  /// receipt then enriches THAT purchase instead of becoming a second one.
  void reconcileWithPurchase(String purchaseId) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        reconcileWithPurchaseId: purchaseId,
        reconcileAsNew: false,
      ),
    );
  }

  /// The user's answer to "which purchase does this receipt belong to?":
  /// a candidate's id, or `null` for "a new purchase". Confirms right away.
  Future<PurchaseConfirmResult?> answerPurchaseChoice(String? purchaseId) {
    state = state.copyWith(
      clearReconciliationQuestion: true,
      draft:
          purchaseId == null
              ? state.draft.copyWith(
                clearReconciliation: true,
                reconcileAsNew: true,
              )
              : state.draft.copyWith(
                reconcileWithPurchaseId: purchaseId,
                reconcileAsNew: false,
              ),
    );
    return confirm();
  }

  /// The user's answer to "which line is which?": for every unresolved receipt
  /// line (by its index in the confirmed request) the purchase line it IS, or
  /// `null` for "bought in addition". Confirms right away.
  Future<PurchaseConfirmResult?> answerLineMapping(
    LineMappingQuestion question,
    Map<int, String?> answers,
  ) {
    final included = state.draft.includedLines;
    final byLineId = <String, String?>{};
    for (final entry in answers.entries) {
      if (entry.key < 0 || entry.key >= included.length) continue;
      byLineId[included[entry.key].id] = entry.value;
    }
    state = state.copyWith(
      clearReconciliationQuestion: true,
      draft: state.draft.copyWith(
        reconcileWithPurchaseId: question.purchaseId,
        reconcileAsNew: false,
        lines: [
          for (final line in state.draft.lines)
            if (!byLineId.containsKey(line.id))
              line
            else if (byLineId[line.id] == null)
              line.copyWith(
                clearReconciliationAnswer: true,
                boughtInAddition: true,
              )
            else
              line.copyWith(
                clearReconciliationAnswer: true,
                reconcilesPurchaseLineId: byLineId[line.id],
              ),
        ],
      ),
    );
    return confirm();
  }

  /// The user closed the question without answering: nothing was confirmed and
  /// nothing was written; the review stays as it is.
  void dismissReconciliationQuestion() {
    state = state.copyWith(clearReconciliationQuestion: true);
  }

  Future<PurchaseConfirmResult?> confirm() async {
    if (!state.draft.canConfirm || state.isSubmitting) return null;
    state = state.copyWith(
      isSubmitting: true,
      clearSubmitError: true,
      clearReconciliationQuestion: true,
    );
    try {
      final workspaceId = ref.read(activeWorkspaceIdProvider);
      final result = await ref
          .read(purchasesRepositoryProvider)
          .confirmPurchase(workspaceId, state.draft);
      // SPEC-028: fired only now — the canonical backend PurchaseTransaction
      // has already been created above. Non-authoritative mirror; that row
      // remains the metric-of-record (see analytics_events.dart).
      analytics.capture(const CaptureConfirmed());
      // Principle 3: one confirmed purchase updates Kitchen/Shopping/
      // Finance/Today/Household together, immediately.
      await syncAllDomains(ref);
      state = state.copyWith(isSubmitting: false, confirmResult: result);
      return result;
    } on ApiException catch (e) {
      // Build 3 closure: "I cannot tell which purchase / which line" is not a
      // failure - nothing was written and the user is asked. The same draft
      // (same key) is confirmed again with the answer.
      final question = ReconciliationQuestion.fromDetail(e.detail);
      if (question != null) {
        state = state.copyWith(
          isSubmitting: false,
          reconciliationQuestion: question,
        );
        return null;
      }
      // Any other 409 means the fingerprint genuinely changed underneath an
      // unchanged key (should not happen given _touchAfterEdit, but is
      // reported honestly rather than silently retried automatically —
      // no hidden retry loop, matching the AI gateway's own philosophy).
      analytics.capture(CaptureFailed.forConfirmation(e));
      state = state.copyWith(isSubmitting: false, submitError: e.message);
      return null;
    } catch (e) {
      analytics.capture(CaptureFailed.forConfirmation(e));
      state = state.copyWith(
        isSubmitting: false,
        submitError: 'Kauf konnte nicht bestätigt werden.',
      );
      return null;
    }
  }

  /// Starts a brand-new capture session (fresh empty draft, fresh key) —
  /// called after the user dismisses a success summary, or explicitly
  /// discards the current draft.
  void resetForNewCapture() {
    state = build();
  }
}

final purchaseDraftControllerProvider =
    AutoDisposeNotifierProvider<PurchaseDraftController, PurchaseDraftState>(
      PurchaseDraftController.new,
    );
