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
    this.kind = PurchaseLineKind.product,
    this.confidence = PurchaseLineConfidence.unknown,
    this.exclusionReason,
    this.userInclusionOverride,
    this.receiptLabel,
    this.memorySource,
    this.expirationDate,
    this.expirationIsEstimate = false,
  });

  /// The retailer text this receipt line was read from, sent on confirm so
  /// the workspace can remember a correction. Never changed by edits.
  final String? receiptLabel;

  /// Where an applied prefill came from (`barcode_catalog` |
  /// `workspace_alias`), purely informational.
  final String? memorySource;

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
  final int? fulfillsShoppingListItemId;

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
    bool? userInclusionOverride,
    bool clearUserInclusionOverride = false,
    String? memorySource,
    DateTime? expirationDate,
    bool? expirationIsEstimate,
    bool clearExpiration = false,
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
      kind: kind,
      confidence: confidence,
      exclusionReason: exclusionReason,
      userInclusionOverride: clearUserInclusionOverride
          ? null
          : (userInclusionOverride ?? this.userInclusionOverride),
      receiptLabel: receiptLabel,
      memorySource: memorySource ?? this.memorySource,
      expirationDate:
          clearExpiration ? null : (expirationDate ?? this.expirationDate),
      expirationIsEstimate: clearExpiration
          ? false
          : (expirationIsEstimate ?? this.expirationIsEstimate),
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
      };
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

class ReceiptMemoryHit {
  const ReceiptMemoryHit({this.match, this.expirySuggestion});

  final ReceiptMemoryMatch? match;
  final DateTime? expirySuggestion;

  factory ReceiptMemoryHit.fromJson(Map<String, dynamic> json) {
    final m = json['match'] as Map<String, dynamic>?;
    final e = json['expiry_suggestion'] as Map<String, dynamic>?;
    return ReceiptMemoryHit(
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
  });

  final String id;
  final String itemName;
  final int? inventoryItemId;
  final int? fulfilledShoppingListItemId;

  factory PurchaseConfirmedLine.fromJson(Map<String, dynamic> json) =>
      PurchaseConfirmedLine(
        id: json['id'] as String? ?? '',
        itemName: json['item_name'] as String? ?? '',
        inventoryItemId: (json['inventory_item_id'] as num?)?.toInt(),
        fulfilledShoppingListItemId:
            (json['fulfilled_shopping_list_item_id'] as num?)?.toInt(),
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
  });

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
  });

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
      );

  /// The exact `PurchaseCreate` wire body for `POST /purchases/{ws}`.
  Map<String, dynamic> toConfirmRequestJson() => {
        'idempotency_key': idempotencyKey,
        if (merchant != null && merchant!.trim().isNotEmpty) 'merchant': merchant!.trim(),
        'lines': [for (final l in includedLines) l.toConfirmedLineJson()],
        if (financeOptIn)
          'finance': {
            if (financePayerMemberId != null) 'payer_member_id': financePayerMemberId,
            if (financeSplit != null) 'split': financeSplit!.toRequestJson(),
          },
      };
}
