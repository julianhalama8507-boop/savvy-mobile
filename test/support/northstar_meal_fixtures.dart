import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/models/northstar_meal_models.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';

Map<String, dynamic> lineJson({
  int position = 0,
  String key = 'reis',
  String name = 'Reis',
  double quantity = 100,
  String unit = 'g',
  bool optional = false,
  String? swappable,
  String transformation = 'scaled',
  String? kind,
  bool? showQuantity,
  double? authoredQuantity,
  int? packageCount,
  double? packageSize,
  String? packageUnit,
}) =>
    {
      'position': position,
      'product_key': key,
      'display_name': name,
      'quantity': quantity,
      'unit': unit,
      'is_optional': optional,
      'ingredient_role': null,
      'swappable': swappable,
      'transformation': transformation,
      'replaced_product_key': null,
      if (kind != null) 'ingredient_kind': kind,
      if (showQuantity != null) 'show_quantity': showQuantity,
      if (authoredQuantity != null) 'authored_quantity': authoredQuantity,
      if (packageCount != null) 'package_count': packageCount,
      if (packageSize != null) 'package_size_amount': packageSize,
      if (packageUnit != null) 'package_size_unit': packageUnit,
    };

Map<String, dynamic> mealJson({
  String planId = 'plan-1',
  String slot = 'dinner',
  String status = 'pending',
  String name = 'Reispfanne',
  String variantId = 'variant-1',
  int? totalMinutes = 30,
  List<String>? instructions = const ['Kochen.', 'Servieren.'],
  String instructionsStatus = 'canonical',
  List<Map<String, dynamic>>? lines,
  String? preparedFrom,
  String date = '2026-10-06',
  int? batchPortions,
  String? prepRole,
  String? prepCookDate,
  String? nutritionPrecision,
  bool? isFuture,
}) =>
    {
      'plan_id': planId,
      'date': date,
      'slot': slot,
      'status': status,
      'name': name,
      'recipe_id': 'recipe-1',
      'variant_id': variantId,
      'variant_source': 'optimizer',
      'servings': 1.0,
      'total_kcal': 650.0,
      'total_protein_g': 30.0,
      'total_carbs_g': 80.0,
      'total_fat_g': 20.0,
      'prep_minutes': totalMinutes == null ? null : 10,
      'cook_minutes': totalMinutes == null ? null : totalMinutes - 10,
      'total_minutes': totalMinutes,
      'instructions': instructions,
      'instructions_status': instructionsStatus,
      'lines': lines ??
          [
            lineJson(position: 0, swappable: 'yes'),
            lineJson(position: 1, key: 'gemuese', name: 'Gemüse', quantity: 150),
            lineJson(position: 2, key: 'salz', name: 'Salz', quantity: 2, optional: true),
          ],
      'prepared_from_meal_id': preparedFrom,
      if (batchPortions != null) 'batch_portions': batchPortions,
      if (prepRole != null) 'prep_role': prepRole,
      if (prepCookDate != null) 'prep_cook_date': prepCookDate,
      if (nutritionPrecision != null) 'nutrition_precision': nutritionPrecision,
      if (isFuture != null) 'is_future': isFuture,
    };

/// A horizon payload: [today] and the next five days, every slot a projection.
Map<String, dynamic> horizonJson(String today) {
  final anchor = DateTime.parse('${today}T00:00:00Z');
  String iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  return {
    'today': today,
    'last_plannable_date': iso(anchor.add(const Duration(days: 5))),
    'meal_prep_lunch_days': 0,
    'days': [
      for (var i = 0; i < 6; i++)
        {
          'date': iso(anchor.add(Duration(days: i))),
          'slots': [
            for (final slot in const ['breakfast', 'lunch', 'dinner'])
              {
                'slot': slot,
                'source': 'projection',
                'recipe_id': 'recipe-1',
                'recipe_name': 'Reispfanne',
                'covered_by_prep_from': null,
                'unavailable_reason': null,
                'plan_id': null,
              },
          ],
        },
    ],
  };
}

Map<String, dynamic> slotJson(String slot, {Map<String, dynamic>? meal, String? reason}) => {
      'slot': slot,
      'meal': meal,
      'recommended_time': {'status': 'unknown', 'reason': 'no_availability_data'},
      'unavailable_reason': reason,
    };

Map<String, dynamic> dayJson(List<Map<String, dynamic>> slots) =>
    {'date': '2026-10-06', 'slots': slots};

/// Scripted repository. Defaults: an empty day; `ensure` returns a dinner meal.
class FakeMealRepository implements NorthstarMealRepository {
  int dayFetches = 0;
  final List<String> dayFetchDates = [];
  final List<String> ensured = [];
  final List<String> ensuredDates = [];
  int horizonEnsures = 0;

  /// The server's business day for the horizon. `null` (the default) makes the
  /// horizon call fail like an unreachable backend, so tests that are not
  /// about the horizon keep the device date they pinned.
  String? horizonToday;
  int horizonNewlyPlanned = 0;
  final List<({String planId, String? expected})> refreshes = [];
  final List<({MealEditMode mode, List<Map<String, dynamic>> changes, bool confirmLimited})> edits = [];

  Map<String, dynamic> Function() onDay = () => dayJson([
        slotJson('breakfast'),
        slotJson('lunch'),
        slotJson('dinner'),
      ]);

  /// Per-date override of [onDay]; `null` = use [onDay].
  Map<String, dynamic> Function(String date)? onDayOf;
  Map<String, dynamic> Function(String slot) onEnsure =
      (slot) => slotJson(slot, meal: mealJson(slot: slot, planId: 'plan-$slot', name: 'Essen $slot'));

  /// Per-date override of [onEnsure]; `null` = use [onEnsure].
  Map<String, dynamic> Function(String date, String slot)? onEnsureOf;
  Map<String, dynamic> Function(String planId) onRefresh = (planId) => {
        'status': 'refreshed',
        'meal': mealJson(planId: planId, name: 'Neues Essen', variantId: 'variant-2'),
      };
  Map<String, dynamic> Function(int call) onEdit = (call) => {
        'status': 'applied',
        'reason': null,
        'meal': mealJson(name: 'Reispfanne', variantId: 'variant-3'),
        'permanent_variant_id': null,
      };
  List<SwapCandidate> candidates = const [
    SwapCandidate(productKey: 'quinoa', displayName: 'Quinoa', requiresConfirmation: false),
  ];

  @override
  Future<MealDay> fetchDay(String workspaceId, String date) async {
    dayFetches++;
    dayFetchDates.add(date);
    return MealDay.fromJson(onDayOf?.call(date) ?? onDay());
  }

  @override
  Future<MealSlotState> ensureSlot(String workspaceId, {required String date, required MealSlotKind slot}) async {
    ensured.add(slot.wire);
    ensuredDates.add(date);
    return MealSlotState.fromJson(onEnsureOf?.call(date, slot.wire) ?? onEnsure(slot.wire));
  }

  @override
  Future<EnsuredHorizon> ensureHorizon(String workspaceId) async {
    horizonEnsures++;
    final today = horizonToday;
    if (today == null) throw StateError('no horizon scripted');
    return EnsuredHorizon.fromJson({
      'newly_planned': horizonNewlyPlanned,
      'horizon': horizonJson(today),
    });
  }

  @override
  Future<MealRefreshResult> refresh(String workspaceId, String planId, {String? expectedVariantId}) async {
    refreshes.add((planId: planId, expected: expectedVariantId));
    return MealRefreshResult.fromJson(onRefresh(planId));
  }

  @override
  Future<MealEditResult> edit(
    String workspaceId, String planId, {
    required MealEditMode mode,
    required List<MealEditChange> changes,
    String? expectedVariantId,
    bool confirmLimited = false,
  }) async {
    edits.add((mode: mode, changes: [for (final c in changes) c.toJson()], confirmLimited: confirmLimited));
    return MealEditResult.fromJson(onEdit(edits.length));
  }

  @override
  Future<List<SwapCandidate>> swapCandidates(String workspaceId, String planId, int position) async => candidates;

  MealPrepSettings prep = const MealPrepSettings(
    enabled: false, lunchFollowUpDays: 0, maxFollowUpDays: 3, notice: 'Hinweis in deiner Verantwortung.',
  );
  final List<({bool enabled, int days})> prepSaves = [];

  @override
  Future<MealPrepSettings> fetchMealPrep() async => prep;

  @override
  Future<MealPrepSettings> saveMealPrep({required bool enabled, required int lunchFollowUpDays}) async {
    prepSaves.add((enabled: enabled, days: lunchFollowUpDays));
    prep = MealPrepSettings(
      enabled: enabled, lunchFollowUpDays: enabled ? lunchFollowUpDays : 0,
      maxFollowUpDays: 3, notice: prep.notice,
    );
    return prep;
  }
}

class FakeDoneTodayRepository implements TodayRepository {
  final List<String> done = [];

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) async {
    done.add(planId);
    return MagicTapResult.fromJson({'plan_id': planId, 'status': 'done', 'logged_kcal': 650.0, 'deductions': []});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}
