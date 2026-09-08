import '../../../core/models/fact_knowledge.dart';
import '../../household/models/household_models.dart';
import 'inventory_models.dart';

/// SPEC-022A.3 — the editable subset of an inventory item, and the ONLY
/// place a `PATCH /inventory/{ws}/{id}` body is built.
///
/// Replaces the old `InventoryItemDraft`, which always serialized
/// `price_per_unit`/`storage_location`/`is_meal_prep` unconditionally —
/// safe as long as those three fields were always confirmed facts, but not
/// anymore: an item can now carry an UNKNOWN or LEGACY (unconfirmed) price/
/// storage/meal-prep state, and blindly sending the compatibility
/// placeholder back would make the backend treat it as a fresh, explicit
/// user confirmation (`price_per_unit_known`/`storage_location_known`/
/// `meal_prep_status_known` all flip to `true` — see
/// `savvy/domain/inventory/service.py::update_item`).
///
/// [pricePerUnit]/[location]/[isPreparedMeal] here are already the FINAL
/// decision of what (if anything) to PATCH for that field — `null` means
/// "do not touch this field", never "clear it". [toRequestJson] therefore
/// omits a `null` field entirely rather than sending it explicitly, which
/// matters because the backend's PATCH mutation loop already treats an
/// omitted key and an explicit `null` identically (skips it) — omitting is
/// simply the more honest wire representation of "nothing new to confirm
/// here".
class InventoryItemEditDraft {
  const InventoryItemEditDraft({
    required this.itemName,
    required this.category,
    required this.expirationDate,
    required this.amount,
    required this.unit,
    required this.ownership,
    required this.pricePerUnit,
    required this.location,
    required this.isPreparedMeal,
  });

  final String itemName;
  final String category;

  /// SPEC-011F: nullable — an item transferred in from Shopping may
  /// genuinely have no known expiry, and editing such an item must not
  /// require inventing one. Unrelated to the SPEC-022A.3 epistemic markers.
  final DateTime? expirationDate;
  final double amount;
  final String unit;
  final ItemOwnership ownership;

  /// The price to confirm/change, or `null` to leave it untouched. `0` is
  /// a valid, real confirmation and is sent like any other value.
  final double? pricePerUnit;

  /// The storage location to confirm/change, or `null` to leave it
  /// untouched.
  final StorageLocation? location;

  /// The meal-prep status to confirm/change, or `null` to leave it
  /// untouched. `false` is a valid, real confirmation ("definitely not
  /// meal prep") and is sent like any other value — never confused with
  /// "untouched".
  final bool? isPreparedMeal;

  /// Builds the final draft from the ORIGINAL [item] plus exactly what the
  /// edit sheet collected, deriving [pricePerUnit]/[location]/
  /// [isPreparedMeal] against the item's own knowledge state so an
  /// unrelated edit (e.g. renaming) can never accidentally promote an
  /// UNKNOWN/LEGACY fact to KNOWN. This is the one place the "did the user
  /// actually change/confirm this field" decision is made — see each
  /// parameter's doc for exactly how.
  factory InventoryItemEditDraft.fromEdit({
    required InventoryItem item,
    required String itemName,
    required String category,
    required DateTime? expirationDate,
    required double amount,
    required String unit,
    required ItemOwnership ownership,

    /// The raw text left in the price field. Empty/whitespace-only means
    /// "never touched" — the edit sheet starts this field empty whenever
    /// the price is not already [FactKnowledge.known] (see
    /// `item_edit_sheet.dart`), so a non-empty value there is always a
    /// real, explicit entry.
    required String enteredPriceText,

    /// The final storage selection, or `null` for "no canonical
    /// selection" — the edit sheet starts this `null` whenever storage is
    /// not already [FactKnowledge.known].
    required StorageLocation? selectedLocation,

    /// The final meal-prep selection, or `null` for "unspecified" — the
    /// edit sheet starts this `null` whenever meal-prep status is not
    /// already [FactKnowledge.known].
    required bool? selectedMealPrep,
  }) {
    final parsedPrice = _parsePrice(enteredPriceText);
    final double? pricePerUnit;
    if (item.priceKnowledge == FactKnowledge.known) {
      // Known: only a genuine change is sent -- an untouched field parses
      // back to exactly the original value and is correctly treated as
      // "nothing to confirm".
      pricePerUnit = (parsedPrice != null && parsedPrice != item.pricePerUnit)
          ? parsedPrice
          : null;
    } else {
      // Unknown/legacy: the field started empty, so any parsed value at
      // all (including a real, explicit 0) is a fresh confirmation.
      pricePerUnit = parsedPrice;
    }

    final StorageLocation? location;
    if (item.storageKnowledge == FactKnowledge.known) {
      location =
          (selectedLocation != null && selectedLocation != item.location)
              ? selectedLocation
              : null;
    } else {
      location = selectedLocation;
    }

    final bool? isPreparedMeal;
    if (item.mealPrepKnowledge == FactKnowledge.known) {
      isPreparedMeal = (selectedMealPrep != null &&
              selectedMealPrep != item.isPreparedMeal)
          ? selectedMealPrep
          : null;
    } else {
      isPreparedMeal = selectedMealPrep;
    }

    return InventoryItemEditDraft(
      itemName: itemName,
      category: category,
      expirationDate: expirationDate,
      amount: amount,
      unit: unit,
      ownership: ownership,
      pricePerUnit: pricePerUnit,
      location: location,
      isPreparedMeal: isPreparedMeal,
    );
  }

  static double? _parsePrice(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed.replaceAll(',', '.'));
  }

  /// PATCH body. `expiration_date` follows the same "omit when unknown"
  /// rule this draft has always used (SPEC-011F); `price_per_unit`/
  /// `storage_location`/`is_meal_prep` are new to SPEC-022A.3 and are
  /// omitted whenever the corresponding field above is `null` — see the
  /// class doc for why that is the correct, truth-safe wire behavior.
  Map<String, dynamic> toRequestJson() {
    final expiry = expirationDate;
    final price = pricePerUnit;
    final loc = location;
    final mealPrep = isPreparedMeal;
    return {
      'item_name': itemName,
      'category': category,
      if (expiry != null)
        'expiration_date': expiry.toIso8601String().split('T').first,
      'amount': amount,
      'unit': unit,
      if (price != null) 'price_per_unit': price,
      if (loc != null) 'storage_location': loc.apiValue,
      if (mealPrep != null) 'is_meal_prep': mealPrep,
      ...ownership.toRequestJson(),
    };
  }
}
