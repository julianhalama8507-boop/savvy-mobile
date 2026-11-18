/// Client-side models for SPEC-024's unified Purchase Capture flow.
///
/// [PurchaseDraft]/[PurchaseDraftLine] are CANDIDATE state only — nothing
/// here is business truth. The backend never sees a "draft"; it only ever
/// sees the final confirmed `PurchaseCreate` body
/// ([PurchaseDraft.toConfirmRequestJson]) built once the user explicitly
/// confirms. Candidate/provenance fields ([PurchaseDraftLine.kind],
/// [PurchaseDraftLine.confidence], [PurchaseDraftLine.exclusionReason]) are
/// dropped at that boundary — they never reach the wire.
library;

import '../../household/models/household_models.dart';
import '../../finance/models/finance_models.dart';

double? _asDoubleOrNull(dynamic v) => v == null ? null : (v as num).toDouble();

String _isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// `dd.MM.` — the short form used for expiry hints.
String formatDayMonth(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.';

/// Where a draft line's initial values came from — purely informational
/// (drives the review UI), never sent to the backend.
enum PurchaseLineSource { receipt, barcode, manual }

/// The receipt-line classification (SPEC-024 receipt_line_filtering).
/// Manual/barcode lines are always [product] — a human explicitly added
/// them, so there is no ambiguity to classify.
enum PurchaseLineKind { product, excluded, needsReview }

enum PurchaseLineConfidence { high, medium, low, unknown }

PurchaseLineKind _kindFromApi(String? value) => switch (value) {
      'product' => PurchaseLineKind.product,
      'excluded' => PurchaseLineKind.excluded,
      _ => PurchaseLineKind.needsReview,
    };

PurchaseLineConfidence _confidenceFromApi(String? value) => switch (value) {
      'high' => PurchaseLineConfidence.high,
      'medium' => PurchaseLineConfidence.medium,
      'low' => PurchaseLineConfidence.low,
      _ => PurchaseLineConfidence.unknown,
    };

/// One CANDIDATE purchase line inside the in-progress Draft. Every field
/// below is honestly nullable/unknown until the user has confirmed it —
/// there is no fabricated default anywhere in this model.
class PurchaseDraftLine {
  const PurchaseDraftLine({
    required this.id,
    required this.source,
    this.rawText,
    this.itemName,
    this.amount,
    this.unit,
    this.packageCount,
    this.packageSizeAmount,
    this.packageSizeUnit,
    this.lineTotal,
    this.barcode,
    this.isFood,
    this.storageLocation,
    this.isMealPrep,
    this.ownership = const ItemOwnership(),
    this.fulfillsShoppingListItemId,
    this.fulfillsShoppingNeedId,
    this.kind = PurchaseLineKind.product,
    this.confidence = PurchaseLineConfidence.unknown,
    this.exclusionReason,
    this.userInclusionOverride,
    this.receiptLabel,
    this.memorySource,
    this.nameSuggestions = const [],
    this.expirationDate,
    this.expirationIsEstimate = false,
    this.reconcilesPurchaseLineId,
    this.boughtInAddition = false,
  });

  /// Build 3 closure - the USER's answer when this receipt is reconciled with
  /// an existing purchase (a finished shopping trip): "this receipt line IS
  /// that line of my purchase" ...
  final String? reconcilesPurchaseLineId;

  /// ... or "this was bought on the trip in addition". Never set by the app on
  /// its own - only from the mapping dialog.
  final bool boughtInAddition;

  /// The retailer text this receipt line was read from, sent on confirm so
  /// the workspace can remember a correction. Never changed by edits.
  final String? receiptLabel;

  /// Where an applied prefill came from (`barcode_catalog` |
  /// `workspace_alias` | `global_alias`), purely informational.
  /// `global_alias` = other users confirmed this product for the same receipt
  /// text at the same merchant - still only a prefill the user reviews.
  final String? memorySource;

  /// Build 3: product names OTHER users confirmed for this receipt text when
  /// they did not agree (a conflicted shared mapping). None of them is applied
  /// - they are offered for the user to pick, and dropped once the user chose
  /// or typed a name.
  final List<String> nameSuggestions;

  /// Expiry for the resulting Inventory item. [expirationIsEstimate] is
  /// true only while this is the untouched suggestion; any edit makes it
  /// a user-confirmed date. `null` = unknown (never fabricated).
  final DateTime? expirationDate;
  final bool expirationIsEstimate;

  /// Optional packaging snapshot ("2 × 500 g"): number of packages and the
  /// physical size of ONE package (`g`/`kg`/`ml`/`l`). A package SIZE is
  /// known or it is not — never guessed. When [packageSizeAmount] is set,
  /// [amount]/[unit] are the TOTAL physical quantity (count × size) and stay
  /// unknown until the user has confirmed [packageCount] (see
  /// [totalFromPackages]). Mirrors `PurchaseLineCreate`'s all-or-none rule.
  final int? packageCount;
  final double? packageSizeAmount;
  final String? packageSizeUnit;

  bool get hasPackageSize => packageSizeAmount != null && packageSizeUnit != null;

  /// `count × size` rounded to kill binary noise (`3 × 0.1`), or `null` while
  /// the count (or size) is unknown.
  static double? totalFromPackages(int? count, double? size) {
    if (count == null || size == null || count < 1 || size <= 0) return null;
    return double.parse((count * size).toStringAsFixed(6));
  }

  /// Client-local identity for list management (add/edit/remove) — never
  /// sent to the backend and never confused with a server-assigned id.
  final String id;

  final PurchaseLineSource source;

  /// The literal receipt text this line came from, when [source] is
  /// [PurchaseLineSource.receipt] — shown in the review UI so the user can
  /// judge a low-confidence/needs-review line against what was actually
  /// printed, without the app ever having invented a name for it.
  final String? rawText;

  final String? itemName;
  final double? amount;
  final String? unit;
  final double? lineTotal;
  final String? barcode;
  final bool? isFood;
  final String? storageLocation; // 'fridge' | 'pantry' | 'freezer' | null
  final bool? isMealPrep;
  final ItemOwnership ownership;

  /// The person's explicit "this line IS that LEGACY list row" (never both
  /// references on one line - see [fulfillsShoppingNeedId]).
  final int? fulfillsShoppingListItemId;

  /// The person's explicit "this line IS that Need" - the `need_id` of a
  /// Northstar row made of exactly ONE Need. Mutually exclusive with
  /// [fulfillsShoppingListItemId]; the backend books the Need's fulfilment in
  /// the same transaction as the purchase.
  final String? fulfillsShoppingNeedId;

  final PurchaseLineKind kind;
  final PurchaseLineConfidence confidence;
  final String? exclusionReason;

  /// The user's own explicit decision, independent of [kind]: `true` =
  /// force-include despite the extractor calling this "excluded" or
  /// "needs_review" (a legitimate override — the user is asserting a real
  /// fact the classifier missed, not fabricating one); `false` =
  /// force-exclude despite the extractor calling this "product" (e.g. a
  /// duplicate scan); `null` = follow [kind]'s own classification.
  final bool? userInclusionOverride;

  bool get isExcluded =>
      userInclusionOverride == false ||
      (userInclusionOverride == null && kind == PurchaseLineKind.excluded);

  /// True when this line is missing a fact the canonical
  /// `PurchaseLineCreate` contract requires (a non-blank name, a positive
  /// amount, a unit), or the extractor itself flagged it as ambiguous.
  /// Never auto-resolved — the user must fill the gap or exclude the line.
  bool get needsReview =>
      !isExcluded &&
      (kind == PurchaseLineKind.needsReview ||
          // A known package size with no confirmed count is an unknown
          // total: the user must say how many packages were bought.
          (hasPackageSize && packageCount == null) ||
          itemName == null ||
          itemName!.trim().isEmpty ||
          amount == null ||
          amount! <= 0 ||
          unit == null ||
          unit!.trim().isEmpty);

  bool get isReadyToConfirm => !isExcluded && !needsReview;

  PurchaseDraftLine copyWith({
    String? itemName,
    bool clearItemName = false,
    double? amount,
    bool clearAmount = false,
    String? unit,
    bool clearUnit = false,
    int? packageCount,
    double? packageSizeAmount,
    String? packageSizeUnit,
    bool clearPackage = false,
    double? lineTotal,
    bool clearLineTotal = false,
    String? barcode,
    bool? isFood,
    bool clearIsFood = false,
    String? storageLocation,
    bool clearStorageLocation = false,
    bool? isMealPrep,
    bool clearIsMealPrep = false,
    ItemOwnership? ownership,
    int? fulfillsShoppingListItemId,
    bool clearFulfillsShoppingListItemId = false,
    String? fulfillsShoppingNeedId,
    bool clearFulfillsShoppingNeedId = false,
    bool? userInclusionOverride,
    bool clearUserInclusionOverride = false,
    String? memorySource,
    List<String>? nameSuggestions,
    DateTime? expirationDate,
    bool? expirationIsEstimate,
    bool clearExpiration = false,
    String? reconcilesPurchaseLineId,
    bool? boughtInAddition,
    bool clearReconciliationAnswer = false,
  }) {
    return PurchaseDraftLine(
      id: id,
      source: source,
      rawText: rawText,
      itemName: clearItemName ? null : (itemName ?? this.itemName),
      amount: clearAmount ? null : (amount ?? this.amount),
      unit: clearUnit ? null : (unit ?? this.unit),
      // The package triple moves as a unit: cleared together, never partly.
      packageCount: clearPackage ? null : (packageCount ?? this.packageCount),
      packageSizeAmount:
          clearPackage ? null : (packageSizeAmount ?? this.packageSizeAmount),
      packageSizeUnit:
          clearPackage ? null : (packageSizeUnit ?? this.packageSizeUnit),
      lineTotal: clearLineTotal ? null : (lineTotal ?? this.lineTotal),
      barcode: barcode ?? this.barcode,
      isFood: clearIsFood ? null : (isFood ?? this.isFood),
      storageLocation:
          clearStorageLocation ? null : (storageLocation ?? this.storageLocation),
      isMealPrep: clearIsMealPrep ? null : (isMealPrep ?? this.isMealPrep),
      ownership: ownership ?? this.ownership,
      fulfillsShoppingListItemId: clearFulfillsShoppingListItemId
          ? null
          : (fulfillsShoppingListItemId ?? this.fulfillsShoppingListItemId),
      fulfillsShoppingNeedId: clearFulfillsShoppingNeedId
          ? null
          : (fulfillsShoppingNeedId ?? this.fulfillsShoppingNeedId),
      kind: kind,
      confidence: confidence,
      exclusionReason: exclusionReason,
      userInclusionOverride: clearUserInclusionOverride
          ? null
          : (userInclusionOverride ?? this.userInclusionOverride),
      receiptLabel: receiptLabel,
      memorySource: memorySource ?? this.memorySource,
      // A name the user set (or cleared) settles a conflict: the suggestions
      // go away unless the caller passes them on explicitly.
      nameSuggestions:
          nameSuggestions ??
          ((itemName != null || clearItemName)
              ? const []
              : this.nameSuggestions),
      expirationDate:
          clearExpiration ? null : (expirationDate ?? this.expirationDate),
      expirationIsEstimate: clearExpiration
          ? false
          : (expirationIsEstimate ?? this.expirationIsEstimate),
      // `clearReconciliationAnswer` drops the PREVIOUS answer; a new one given
      // in the same call is what remains.
      reconcilesPurchaseLineId:
          reconcilesPurchaseLineId ??
          (clearReconciliationAnswer ? null : this.reconcilesPurchaseLineId),
      boughtInAddition:
          boughtInAddition ??
          (clearReconciliationAnswer ? false : this.boughtInAddition),
    );
  }

  /// The exact wire body for one `PurchaseLineCreate` — only called once
  /// [isReadyToConfirm] is true. Candidate-only fields ([kind],
  /// [confidence], [exclusionReason], [rawText], [id]) are deliberately
  /// absent: canonical Purchase truth never carries draft provenance.
  Map<String, dynamic> toConfirmedLineJson() => {
        'item_name': itemName!.trim(),
        'amount': amount,
        'unit': unit!.trim(),
        // Packaging only ever travels as a COMPLETE, user-confirmed triple
        // whose total matches amount/unit (the backend re-verifies it).
        if (hasPackageSize && packageCount != null) ...{
          'package_count': packageCount,
          'package_size_amount': packageSizeAmount,
          'package_size_unit': packageSizeUnit,
        },
        if (lineTotal != null) 'line_total': lineTotal,
        if (barcode != null && barcode!.isNotEmpty) 'barcode': barcode,
        if (source == PurchaseLineSource.receipt &&
            receiptLabel != null &&
            receiptLabel!.trim().isNotEmpty)
          'receipt_label': receiptLabel!.trim(),
        if (expirationDate != null) ...{
          'expiration_date': _isoDay(expirationDate!),
          'expiration_source':
              expirationIsEstimate ? 'estimated' : 'user_confirmed',
        },
        if (isFood != null) 'is_food': isFood,
        if (storageLocation != null) 'storage_location': storageLocation,
        if (isMealPrep != null) 'is_meal_prep': isMealPrep,
        ...ownership.toRequestJson(),
        if (fulfillsShoppingListItemId != null)
          'fulfills_shopping_list_item_id': fulfillsShoppingListItemId,
        if (fulfillsShoppingNeedId != null)
          'fulfills_shopping_need_id': fulfillsShoppingNeedId,
        if (reconcilesPurchaseLineId != null)
          'reconciles_purchase_line_id': reconcilesPurchaseLineId,
        if (boughtInAddition) 'bought_in_addition': true,
      };
}

/// One existing purchase (always the user's own) a confirmed receipt may belong
/// to - from the backend's `reconciliation_choice_required` answer.
class ReconciliationCandidate {
  const ReconciliationCandidate({
    required this.purchaseId,
    required this.occurredAt,
    required this.itemNames,
    required this.lineCount,
    required this.alreadyReconciled,
    this.otherMember = false,
  });

  final String purchaseId;
  final DateTime occurredAt;
  final List<String> itemNames;
  final int lineCount;

  /// A receipt was already attached to this purchase: it cannot take another.
  final bool alreadyReconciled;

  /// A household trip ANOTHER member finished. The backend lists it so the
  /// receipt is asked about instead of silently becoming a second purchase,
  /// but only whoever finished the trip may attach the receipt to it.
  final bool otherMember;

  /// Whether the user may answer "it belongs to this purchase".
  bool get selectable => !alreadyReconciled && !otherMember;

  factory ReconciliationCandidate.fromJson(Map<String, dynamic> json) =>
      ReconciliationCandidate(
        purchaseId: json['purchase_id'] as String,
        occurredAt: DateTime.parse(json['occurred_at'] as String),
        itemNames: [
          for (final n in json['item_names'] as List<dynamic>? ?? const [])
            if (n is String) n,
        ],
        lineCount: (json['line_count'] as num?)?.toInt() ?? 0,
        alreadyReconciled: json['already_reconciled'] as bool? ?? false,
        otherMember: json['other_member'] as bool? ?? false,
      );
}

/// A receipt line the backend could not place in the purchase being reconciled.
class UnresolvedReceiptLine {
  const UnresolvedReceiptLine({
    required this.index,
    required this.itemName,
    required this.amount,
    required this.unit,
    this.lineTotal,
    this.suggestedPurchaseLineId,
  });

  /// Position in the confirmed request's `lines` (= the draft's included lines).
  final int index;
  final String itemName;
  final double amount;
  final String unit;
  final double? lineTotal;

  /// A related line of the purchase - shown preselected, applied only by the
  /// user's own confirmation.
  final String? suggestedPurchaseLineId;
}

/// A line of the existing purchase no receipt line was paired with yet.
class OpenPurchaseLine {
  const OpenPurchaseLine({
    required this.purchaseLineId,
    required this.itemName,
    required this.amount,
    required this.unit,
  });

  final String purchaseLineId;
  final String itemName;
  final double amount;
  final String unit;
}

/// What the backend needs the USER to decide before a receipt is confirmed.
/// Nothing was written when one of these comes back.
sealed class ReconciliationQuestion {
  const ReconciliationQuestion();

  /// Parses FastAPI's structured 409 `detail`; `null` for any other error.
  static ReconciliationQuestion? fromDetail(Map<String, dynamic>? detail) {
    if (detail == null) return null;
    switch (detail['code']) {
      case 'reconciliation_choice_required':
        final raw = detail['candidates'];
        if (raw is! List || raw.isEmpty) return null;
        return PurchaseChoiceQuestion([
          for (final c in raw)
            if (c is Map<String, dynamic>) ReconciliationCandidate.fromJson(c),
        ]);
      case 'reconciliation_lines_unresolved':
        final purchaseId = detail['purchase_id'];
        final unresolved = detail['unresolved_receipt_lines'];
        final open = detail['open_purchase_lines'];
        if (purchaseId is! String || unresolved is! List || open is! List) {
          return null;
        }
        return LineMappingQuestion(
          purchaseId: purchaseId,
          unresolved: [
            for (final u in unresolved)
              if (u is Map<String, dynamic>)
                UnresolvedReceiptLine(
                  index: (u['index'] as num).toInt(),
                  itemName: u['item_name'] as String? ?? '',
                  amount: (u['amount'] as num?)?.toDouble() ?? 0,
                  unit: u['unit'] as String? ?? '',
                  lineTotal: (u['line_total'] as num?)?.toDouble(),
                  suggestedPurchaseLineId:
                      u['suggested_purchase_line_id'] as String?,
                ),
          ],
          openLines: [
            for (final o in open)
              if (o is Map<String, dynamic>)
                OpenPurchaseLine(
                  purchaseLineId: o['purchase_line_id'] as String,
                  itemName: o['item_name'] as String? ?? '',
                  amount: (o['amount'] as num?)?.toDouble() ?? 0,
                  unit: o['unit'] as String? ?? '',
                ),
          ],
        );
    }
    return null;
  }
}

/// "Does this receipt belong to one of these purchases - or is it a new one?"
class PurchaseChoiceQuestion extends ReconciliationQuestion {
  const PurchaseChoiceQuestion(this.candidates);
  final List<ReconciliationCandidate> candidates;
}

/// "Which line of your purchase is this receipt line - or was it bought in
/// addition?"
class LineMappingQuestion extends ReconciliationQuestion {
  const LineMappingQuestion({
    required this.purchaseId,
    required this.unresolved,
    required this.openLines,
  });

  final String purchaseId;
  final List<UnresolvedReceiptLine> unresolved;
  final List<OpenPurchaseLine> openLines;
}

/// One line of the read-only `receipt-memory/lookup` answer: what this
/// workspace already confirmed about a receipt label, plus an expiry
/// ESTIMATE. Both are suggestions for the review, never facts.
class ReceiptMemoryMatch {
  const ReceiptMemoryMatch({
    required this.source,
    required this.displayName,
    this.barcode,
    this.packageSizeAmount,
    this.packageSizeUnit,
  });

  final String source;
  final String displayName;
  final String? barcode;
  final double? packageSizeAmount;
  final String? packageSizeUnit;
}

/// One candidate of a CONFLICTED shared mapping (users confirmed different
/// products for the same receipt text).
class ReceiptMemorySuggestion {
  const ReceiptMemorySuggestion({
    required this.displayName,
    required this.confirmationCount,
  });

  final String displayName;
  final int confirmationCount;
}

class ReceiptMemoryHit {
  const ReceiptMemoryHit({
    this.match,
    this.expirySuggestion,
    this.conflictingSuggestions = const [],
  });

  final ReceiptMemoryMatch? match;
  final DateTime? expirySuggestion;

  /// Non-empty only when the shared mapping is conflicted: the backend chose
  /// no winner ([match] is then `null`) and these are offered for picking.
  final List<ReceiptMemorySuggestion> conflictingSuggestions;

  factory ReceiptMemoryHit.fromJson(Map<String, dynamic> json) {
    final m = json['match'] as Map<String, dynamic>?;
    final e = json['expiry_suggestion'] as Map<String, dynamic>?;
    final conflicts = json['conflicting_suggestions'] as List<dynamic>?;
    return ReceiptMemoryHit(
      conflictingSuggestions: [
        for (final c in conflicts ?? const <dynamic>[])
          if (c is Map<String, dynamic> &&
              (c['display_name'] as String? ?? '').trim().isNotEmpty)
            ReceiptMemorySuggestion(
              displayName: (c['display_name'] as String).trim(),
              confirmationCount: (c['confirmation_count'] as num?)?.toInt() ?? 0,
            ),
      ],
      match: m == null
          ? null
          : ReceiptMemoryMatch(
              source: m['source'] as String? ?? 'workspace_alias',
              displayName: m['display_name'] as String? ?? '',
              barcode: m['barcode'] as String?,
              packageSizeAmount: _asDoubleOrNull(m['package_size_amount']),
              packageSizeUnit: m['package_size_unit'] as String?,
            ),
      expirySuggestion:
          e == null ? null : DateTime.tryParse(e['expires_on'] as String? ?? ''),
    );
  }
}

/// Applies a memory/estimate hit to a freshly extracted receipt line.
///
/// Priority (user stays in control, review is never skipped): what the
/// receipt itself printed wins, then the remembered values, then the AI
/// draft. Concretely: a remembered name replaces the AI draft name; a
/// remembered package size is used only when the receipt printed neither a
/// package size nor a physical quantity, and the package COUNT is taken
/// only from a whole number the receipt stated (never assumed to be 1).
PurchaseDraftLine applyReceiptMemory(PurchaseDraftLine line, ReceiptMemoryHit? hit) {
  if (hit == null) return line;
  var out = line;
  final match = hit.match;
  if (match == null && hit.conflictingSuggestions.isNotEmpty) {
    // Other users disagreed about this receipt text: nothing is applied. The
    // line keeps what the receipt / the draft said and only CARRIES the
    // candidates for the review.
    out = out.copyWith(
      nameSuggestions: [
        for (final s in hit.conflictingSuggestions) s.displayName,
      ],
    );
  }
  if (match != null && match.displayName.trim().isNotEmpty) {
    out = out.copyWith(
      itemName: match.displayName.trim(),
      barcode: match.barcode,
      memorySource: match.source,
    );
    final size = match.packageSizeAmount;
    final sizeUnit = match.packageSizeUnit;
    final unitLower = out.unit?.trim().toLowerCase();
    final statedPhysical = out.amount != null &&
        unitLower != null &&
        const {'g', 'kg', 'ml', 'l'}.contains(unitLower);
    if (!out.hasPackageSize && size != null && sizeUnit != null && !statedPhysical) {
      final stated = out.amount;
      final count = (stated != null && stated >= 1 && stated == stated.roundToDouble())
          ? stated.toInt()
          : null;
      final total = PurchaseDraftLine.totalFromPackages(count, size);
      out = out.copyWith(
        packageCount: count,
        packageSizeAmount: size,
        packageSizeUnit: sizeUnit,
        amount: total,
        clearAmount: total == null,
        unit: sizeUnit,
      );
    }
  }
  if (hit.expirySuggestion != null && out.expirationDate == null) {
    out = out.copyWith(expirationDate: hit.expirySuggestion, expirationIsEstimate: true);
  }
  return out;
}

/// One candidate line as the backend's receipt-draft extraction reported
/// it — mirrors `ReceiptDraftLineOut`.
class ReceiptDraftLineCandidate {
  const ReceiptDraftLineCandidate({
    required this.rawText,
    this.itemName,
    this.quantity,
    this.unit,
    this.lineTotal,
    this.barcode,
    this.isFood,
    required this.kind,
    this.exclusionReason,
    required this.confidence,
    this.packageCount,
    this.packageSizeAmount,
    this.packageSizeUnit,
  });

  final String rawText;
  final String? itemName;
  final double? quantity;
  final String? unit;

  /// Explicit packaging the receipt printed (complete triple or all null).
  /// When a size is present, [quantity]/[unit] are null and the count may
  /// be null too ("size printed, count not") — never assumed to be 1.
  final int? packageCount;
  final double? packageSizeAmount;
  final String? packageSizeUnit;
  final double? lineTotal;
  final String? barcode;
  final bool? isFood;
  final String kind;
  final String? exclusionReason;
  final String confidence;

  factory ReceiptDraftLineCandidate.fromJson(Map<String, dynamic> json) =>
      ReceiptDraftLineCandidate(
        rawText: json['raw_text'] as String? ?? '',
        itemName: json['item_name'] as String?,
        quantity: _asDoubleOrNull(json['quantity']),
        unit: json['unit'] as String?,
        lineTotal: _asDoubleOrNull(json['line_total']),
        barcode: json['barcode'] as String?,
        isFood: json['is_food'] as bool?,
        kind: json['kind'] as String? ?? 'needs_review',
        exclusionReason: json['exclusion_reason'] as String?,
        confidence: json['confidence'] as String? ?? 'low',
        packageCount: (json['package_count'] as num?)?.toInt(),
        packageSizeAmount: _asDoubleOrNull(json['package_size_amount']),
        packageSizeUnit: json['package_size_unit'] as String?,
      );

  bool get _hasPackageSize => packageSizeAmount != null && packageSizeUnit != null;

  PurchaseDraftLine toDraftLine(String localId) => PurchaseDraftLine(
        id: localId,
        source: PurchaseLineSource.receipt,
        rawText: rawText,
        itemName: itemName,
        // With a package size the canonical amount/unit is the TOTAL
        // physical quantity: known only once the count is (never assumed).
        amount: _hasPackageSize
            ? PurchaseDraftLine.totalFromPackages(packageCount, packageSizeAmount)
            : quantity,
        unit: _hasPackageSize ? packageSizeUnit : unit,
        packageCount: _hasPackageSize ? packageCount : null,
        packageSizeAmount: _hasPackageSize ? packageSizeAmount : null,
        packageSizeUnit: _hasPackageSize ? packageSizeUnit : null,
        lineTotal: lineTotal,
        barcode: barcode,
        isFood: isFood,
        receiptLabel: (itemName?.trim().isNotEmpty ?? false)
            ? itemName!.trim()
            : (rawText.trim().isEmpty ? null : rawText.trim()),
        kind: _kindFromApi(kind),
        confidence: _confidenceFromApi(confidence),
        exclusionReason: exclusionReason,
      );
}

/// Mirrors `ReceiptDraftOut`. `status == 'unavailable'` always carries an
/// empty [lines] — see the backend gateway's docstring for why there is no
/// local fallback for a receipt photo.
class ReceiptDraftResult {
  const ReceiptDraftResult({
    required this.lines,
    this.merchant,
    this.occurredAtHint,
    required this.status,
    required this.provider,
    required this.degraded,
    this.errorCode,
    this.model,
    required this.requestId,
  });

  final List<ReceiptDraftLineCandidate> lines;
  final String? merchant;
  final String? occurredAtHint;
  final String status; // 'ok' | 'unavailable'
  final String provider;
  final bool degraded;
  final String? errorCode;
  final String? model;
  final String requestId;

  bool get isUnavailable => status == 'unavailable';

  factory ReceiptDraftResult.fromJson(Map<String, dynamic> json) => ReceiptDraftResult(
        lines: (json['lines'] as List<dynamic>? ?? const [])
            .map((l) => ReceiptDraftLineCandidate.fromJson(l as Map<String, dynamic>))
            .toList(),
        merchant: json['merchant'] as String?,
        occurredAtHint: json['occurred_at_hint'] as String?,
        status: json['status'] as String? ?? 'unavailable',
        provider: json['provider'] as String? ?? 'unavailable',
        degraded: json['degraded'] as bool? ?? true,
        errorCode: json['error_code'] as String?,
        model: json['model'] as String?,
        requestId: json['request_id'] as String? ?? '',
      );
}

/// One CONFIRMED line as the canonical backend returned it — mirrors
/// `PurchaseLineOut`. Used only to build the truthful post-confirm success
/// summary; never re-entered into the Draft.
class PurchaseConfirmedLine {
  const PurchaseConfirmedLine({
    required this.id,
    required this.itemName,
    required this.inventoryItemId,
    required this.fulfilledShoppingListItemId,
    this.quantityReconciliation,
  });

  final String id;
  final String itemName;
  final int? inventoryItemId;
  final int? fulfilledShoppingListItemId;

  /// Only on a line a receipt was reconciled with - what the receipt meant
  /// for the line's QUANTITY, exactly as the backend decided it: `same`,
  /// `corrected`, `established`, `stock_gone` or `unresolved`. `null` on any
  /// other line (and from a backend older than quantity reconciliation).
  final String? quantityReconciliation;

  /// The stock was changed to the quantity the receipt confirmed.
  bool get quantityCorrected =>
      quantityReconciliation == 'corrected' ||
      quantityReconciliation == 'established';

  /// The receipt's unit cannot be compared with the booked one (g vs ml,
  /// pieces vs g): the backend converted nothing and left the stock alone.
  bool get quantityUnresolved => quantityReconciliation == 'unresolved';

  factory PurchaseConfirmedLine.fromJson(Map<String, dynamic> json) =>
      PurchaseConfirmedLine(
        id: json['id'] as String? ?? '',
        itemName: json['item_name'] as String? ?? '',
        inventoryItemId: (json['inventory_item_id'] as num?)?.toInt(),
        fulfilledShoppingListItemId:
            (json['fulfilled_shopping_list_item_id'] as num?)?.toInt(),
        quantityReconciliation: json['quantity_reconciliation'] as String?,
      );
}

/// Mirrors `PurchaseOut` — the canonical, confirmed result. Every summary
/// statement the success screen shows is derived from this, never guessed.
class PurchaseConfirmResult {
  const PurchaseConfirmResult({
    required this.id,
    required this.workspaceId,
    this.merchant,
    required this.occurredAt,
    required this.lines,
    this.foodExpenseId,
    this.foodExpenseAmount,
    required this.replayed,
    this.reconciled = false,
    this.financeSuppressed = false,
  });

  /// Build 3 closure: no purchase was created - the confirmed receipt was
  /// attached to the purchase that already existed ([id] is that purchase).
  /// Nothing was acquired or booked a second time.
  final bool reconciled;

  /// The user deleted this purchase's expense earlier, so the backend did
  /// NOT book it again for the receipt. Backend truth - never client state.
  final bool financeSuppressed;

  /// Lines whose stock the backend changed to the receipt's quantity.
  int get quantityCorrectedCount =>
      lines.where((l) => l.quantityCorrected).length;

  /// Lines whose quantity the backend could not reconcile (see
  /// [PurchaseConfirmedLine.quantityUnresolved]).
  int get quantityUnresolvedCount =>
      lines.where((l) => l.quantityUnresolved).length;

  final String id;
  final String workspaceId;
  final String? merchant;
  final DateTime occurredAt;
  final List<PurchaseConfirmedLine> lines;
  final String? foodExpenseId;
  final double? foodExpenseAmount;
  final bool replayed;

  int get inventoryItemsCreated =>
      lines.where((l) => l.inventoryItemId != null).length;

  int get shoppingItemsFulfilled =>
      lines.where((l) => l.fulfilledShoppingListItemId != null).length;

  factory PurchaseConfirmResult.fromJson(Map<String, dynamic> json) =>
      PurchaseConfirmResult(
        id: json['id'] as String? ?? '',
        workspaceId: json['workspace_id'] as String? ?? '',
        merchant: json['merchant'] as String?,
        occurredAt: DateTime.parse(json['occurred_at'] as String),
        lines: (json['lines'] as List<dynamic>? ?? const [])
            .map((l) => PurchaseConfirmedLine.fromJson(l as Map<String, dynamic>))
            .toList(),
        foodExpenseId: json['food_expense_id'] as String?,
        foodExpenseAmount: _asDoubleOrNull(json['food_expense_amount']),
        replayed: json['replayed'] as bool? ?? false,
        reconciled: json['reconciled'] as bool? ?? false,
        financeSuppressed: json['finance_suppressed'] as bool? ?? false,
      );
}

/// The in-progress capture session. Stateless on the backend — this whole
/// object lives only in the Riverpod controller until the user confirms.
class PurchaseDraft {
  const PurchaseDraft({
    required this.lines,
    this.merchant,
    this.occurredAtHint,
    this.financeOptIn = false,
    this.financeSplit,
    this.financePayerMemberId,
    required this.idempotencyKey,
    this.reconcileWithPurchaseId,
    this.reconcileAsNew = false,
  });

  /// Build 3 closure - one real shopping trip is ONE purchase. Set when it is
  /// KNOWN which existing purchase this capture belongs to: carried over from a
  /// just finished shopping trip, or the user's answer to the backend's
  /// question. Never derived by the app.
  final String? reconcileWithPurchaseId;

  /// The user's explicit answer "this is its own, new purchase".
  final bool reconcileAsNew;

  final List<PurchaseDraftLine> lines;
  final String? merchant;

  /// Raw, unresolved text from receipt extraction (e.g. "12.03.2026") —
  /// never parsed into an authoritative `occurred_at`; omitting it on
  /// confirm lets the backend use its own server clock, exactly like a
  /// manual/barcode purchase does.
  final String? occurredAtHint;

  final bool financeOptIn;
  final ExpenseSplitInput? financeSplit;
  final String? financePayerMemberId;

  final String idempotencyKey;

  List<PurchaseDraftLine> get includedLines =>
      lines.where((l) => !l.isExcluded).toList();

  bool get hasLinesNeedingReview => includedLines.any((l) => l.needsReview);

  bool get canConfirm =>
      includedLines.isNotEmpty && !hasLinesNeedingReview;

  /// True when at least one included line is confirmed food with a known
  /// price — the only condition under which the Finance opt-in can do
  /// anything (mirrors the backend's own
  /// `_validate_no_missing_food_price`/food-total rule).
  bool get hasConfirmableFoodTotal => includedLines
      .any((l) => l.isFood == true && l.lineTotal != null && l.lineTotal! > 0);

  PurchaseDraft copyWith({
    List<PurchaseDraftLine>? lines,
    String? merchant,
    bool clearMerchant = false,
    String? occurredAtHint,
    bool? financeOptIn,
    ExpenseSplitInput? financeSplit,
    bool clearFinanceSplit = false,
    String? financePayerMemberId,
    bool clearFinancePayerMemberId = false,
    String? idempotencyKey,
    String? reconcileWithPurchaseId,
    bool? reconcileAsNew,
    bool clearReconciliation = false,
  }) =>
      PurchaseDraft(
        lines: lines ?? this.lines,
        merchant: clearMerchant ? null : (merchant ?? this.merchant),
        occurredAtHint: occurredAtHint ?? this.occurredAtHint,
        financeOptIn: financeOptIn ?? this.financeOptIn,
        financeSplit: clearFinanceSplit ? null : (financeSplit ?? this.financeSplit),
        financePayerMemberId: clearFinancePayerMemberId
            ? null
            : (financePayerMemberId ?? this.financePayerMemberId),
        idempotencyKey: idempotencyKey ?? this.idempotencyKey,
        // `clearReconciliation` drops the PREVIOUS answer; a new one given in
        // the same call is what remains.
        reconcileWithPurchaseId:
            reconcileWithPurchaseId ??
            (clearReconciliation ? null : this.reconcileWithPurchaseId),
        reconcileAsNew:
            reconcileAsNew ??
            (clearReconciliation ? false : this.reconcileAsNew),
      );

  /// How this purchase was captured, for the backend's provenance column:
  /// `receipt` as soon as one confirmed line came from a receipt photo,
  /// `barcode` when every line was scanned, otherwise `manual`. A plain fact
  /// about the lines - `null` only for an empty purchase.
  String? get origin {
    final sources = {for (final l in includedLines) l.source};
    if (sources.isEmpty) return null;
    if (sources.contains(PurchaseLineSource.receipt)) return 'receipt';
    if (sources.length == 1 && sources.single == PurchaseLineSource.barcode) {
      return 'barcode';
    }
    return 'manual';
  }

  /// The exact `PurchaseCreate` wire body for `POST /purchases/{ws}`.
  Map<String, dynamic> toConfirmRequestJson() => {
        'idempotency_key': idempotencyKey,
        if (origin != null) 'origin': origin,
        if (reconcileWithPurchaseId != null)
          'reconcile_with_purchase_id': reconcileWithPurchaseId,
        if (reconcileAsNew) 'reconcile_as_new': true,
        if (merchant != null && merchant!.trim().isNotEmpty) 'merchant': merchant!.trim(),
        'lines': [for (final l in includedLines) l.toConfirmedLineJson()],
        if (financeOptIn)
          'finance': {
            if (financePayerMemberId != null) 'payer_member_id': financePayerMemberId,
            if (financeSplit != null) 'split': financeSplit!.toRequestJson(),
          },
      };
}
