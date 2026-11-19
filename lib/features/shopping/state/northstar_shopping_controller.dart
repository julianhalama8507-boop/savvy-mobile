import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/cross_world_refresh.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../auth/state/session_controller.dart';
import '../../commands/data/command_repository.dart';
import '../../commands/models/command_models.dart';
import '../data/northstar_shopping_repository.dart';
import '../models/northstar_shopping_models.dart';

/// What happened to a "remove this entry" request. Only [NorthstarRemoved]
/// means the Need is gone; a refusal or a failure is never shown as success.
sealed class NorthstarRemoveOutcome {
  const NorthstarRemoveOutcome();
}

/// The backend cancelled the Need (or had already cancelled it: [replayed]).
class NorthstarRemoved extends NorthstarRemoveOutcome {
  const NorthstarRemoved({required this.replayed});
  final bool replayed;
}

/// The backend understood the request and refused it (a plan-derived Need,
/// not the person's to remove, already bought, no longer there).
class NorthstarRemoveRefused extends NorthstarRemoveOutcome {
  const NorthstarRemoveRefused(this.message);
  final String message;
}

/// The request did not complete (offline, server error, forbidden).
class NorthstarRemoveFailed extends NorthstarRemoveOutcome {
  const NorthstarRemoveFailed(this.message);
  final String message;
}

String _refusalText(String? reason) => switch (reason) {
  'derived_need_requires_meal_change' =>
    'Dieser Eintrag gehört zu einem geplanten Gericht. Ändere oder entferne das Gericht.',
  'need_not_cancellable' => 'Diesen Eintrag kannst du nicht entfernen.',
  'need_already_fulfilled' => 'Dieser Eintrag wurde schon gekauft.',
  'focus_not_found' => 'Dieser Eintrag existiert nicht mehr.',
  _ => 'Der Eintrag wurde nicht entfernt.',
};

/// UI state of the Northstar Shopping surface.
///
/// Everything price- or quantity-related comes from the backend projection;
/// this state only adds what the user chose (scope, selected rows) and the
/// progress of a finish.
class NorthstarShoppingState {
  const NorthstarShoppingState({
    required this.scope,
    required this.projection,
    this.selectedKeys = const <String>{},
    this.confirmedTotals = const <String, double>{},
    this.foodChoices = const <String, bool>{},
    this.finishing = false,
    this.finishError,
    this.lastFinishReplayed = false,
    this.lastFinish,
  });

  final NorthstarShoppingScope scope;
  final AsyncValue<NorthstarShoppingProjection> projection;

  /// `projection_key`s of the rows the user ticked for this trip.
  final Set<String> selectedKeys;

  /// What the user CONFIRMED they paid per ticked row (`projection_key` ->
  /// EUR for the whole row). Only explicit user input ever lands here - never
  /// the projection's estimate. A row without an entry is finished unpriced.
  final Map<String, double> confirmedTotals;

  /// The person's explicit "Lebensmittel? Ja / Nein" per ticked row
  /// (`projection_key` -> answer), valid for THIS trip only. A row without an
  /// entry is unanswered (unknown) - never `false`.
  final Map<String, bool> foodChoices;
  final bool finishing;
  final String? finishError;
  final bool lastFinishReplayed;

  /// The backend's answer to the last accepted finish (what was booked).
  final NorthstarFinishResult? lastFinish;

  /// Sum of the confirmed prices of the ticked rows, or `null` when none of
  /// them has a confirmed price.
  double? get confirmedTotal {
    double? sum;
    for (final key in selectedKeys) {
      final value = confirmedTotals[key];
      if (value != null) sum = (sum ?? 0) + value;
    }
    return sum;
  }

  /// Ticked rows with a confirmed price whose food status is unknown (the
  /// backend does not classify them and the person gave no answer). Their
  /// amounts are NOT booked as food expenses; the footer warns about them.
  int get unclassifiedPricedCount {
    var n = 0;
    for (final item in selectedItems) {
      if (confirmedTotals[item.projectionKey] == null) continue;
      if (item.isKnownFood) continue;
      if (foodChoices[item.projectionKey] != null) continue;
      n++;
    }
    return n;
  }

  List<NorthstarProjectionItem> get selectedItems {
    final data = projection.valueOrNull;
    if (data == null) return const [];
    return [
      for (final i in data.items)
        if (selectedKeys.contains(i.projectionKey)) i,
    ];
  }

  NorthstarShoppingState copyWith({
    NorthstarShoppingScope? scope,
    AsyncValue<NorthstarShoppingProjection>? projection,
    Set<String>? selectedKeys,
    Map<String, double>? confirmedTotals,
    Map<String, bool>? foodChoices,
    bool? finishing,
    String? finishError,
    bool clearFinishError = false,
    bool? lastFinishReplayed,
    NorthstarFinishResult? lastFinish,
  }) => NorthstarShoppingState(
    scope: scope ?? this.scope,
    projection: projection ?? this.projection,
    selectedKeys: selectedKeys ?? this.selectedKeys,
    confirmedTotals: confirmedTotals ?? this.confirmedTotals,
    foodChoices: foodChoices ?? this.foodChoices,
    finishing: finishing ?? this.finishing,
    finishError: clearFinishError ? null : (finishError ?? this.finishError),
    lastFinishReplayed: lastFinishReplayed ?? this.lastFinishReplayed,
    lastFinish: lastFinish ?? this.lastFinish,
  );
}

final northstarShoppingControllerProvider = NotifierProvider.autoDispose<
  NorthstarShoppingController,
  NorthstarShoppingState
>(NorthstarShoppingController.new);

/// The scope the NEXT Northstar Shopping controller starts in, set by a flow
/// that wants the list opened on "Haushalt" while the controller is not
/// resident (a household Quick Add made from the Kitchen). Consumed (cleared)
/// by [NorthstarShoppingController.build]; a resident controller is switched
/// directly through [NorthstarShoppingController.showScope] instead.
final northstarPendingScopeProvider =
    StateProvider<NorthstarShoppingScope?>((ref) => null);

class NorthstarShoppingController
    extends AutoDisposeNotifier<NorthstarShoppingState> {
  bool _disposed = false;
  int _generation = 0;

  /// Idempotency key of the checkout in flight / last failed. Generated once
  /// per basket, reused on retry, dropped on success or when the basket
  /// changes (a changed basket is a different checkout).
  String? _finishKey;
  String? _finishSignature;

  /// Exposed for tests only.
  String? get debugFinishKey => _finishKey;

  @override
  NorthstarShoppingState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    final pending = ref.read(northstarPendingScopeProvider);
    if (pending != null) {
      // One-shot: the request is honoured once, then forgotten.
      Future.microtask(() {
        if (!_disposed) ref.read(northstarPendingScopeProvider.notifier).state = null;
      });
    }
    Future.microtask(() => _load());
    return NorthstarShoppingState(
      scope: pending ?? NorthstarShoppingScope.personal,
      projection: const AsyncValue.loading(),
    );
  }

  Future<void> refresh() => _load(silent: true);

  /// Opens [scope] and brings it up to date: switches to it, or - when it is
  /// already the one showing - refreshes it.
  Future<void> showScope(NorthstarShoppingScope scope) async {
    if (state.scope == scope) return refresh();
    await setScope(scope);
  }

  Future<void> setScope(NorthstarShoppingScope scope) async {
    if (scope == state.scope) return;
    _finishKey = null;
    _finishSignature = null;
    state = NorthstarShoppingState(
      scope: scope,
      projection: const AsyncValue.loading(),
    );
    await _load();
  }

  void toggleSelected(String projectionKey) {
    final next = {...state.selectedKeys};
    final totals = {...state.confirmedTotals};
    final choices = {...state.foodChoices};
    // Un-ticking a row drops its confirmed price (and food answer) with it.
    if (next.remove(projectionKey)) {
      totals.remove(projectionKey);
      choices.remove(projectionKey);
    } else {
      next.add(projectionKey);
    }
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(
      selectedKeys: next,
      confirmedTotals: totals,
      foodChoices: choices,
      clearFinishError: true,
    );
  }

  void clearSelection() {
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(
      selectedKeys: const {},
      confirmedTotals: const {},
      foodChoices: const {},
      clearFinishError: true,
    );
  }

  /// Records (or with `null` removes) what the user confirmed they paid for a
  /// ticked row. Ignored for rows that are not ticked or while finishing; a
  /// negative or non-finite amount is never stored.
  ///
  /// [isFood] is the person's explicit "Lebensmittel? Ja / Nein" for this trip
  /// (`null` = no answer). It is kept only together with a confirmed price: a
  /// removed price drops the answer too. Changing it changes the basket, so the
  /// next finish gets a new idempotency key.
  void setConfirmedTotal(String projectionKey, double? total, {bool? isFood}) {
    if (state.finishing || !state.selectedKeys.contains(projectionKey)) return;
    final totals = {...state.confirmedTotals};
    final choices = {...state.foodChoices};
    if (total == null) {
      totals.remove(projectionKey);
      choices.remove(projectionKey);
    } else {
      if (!total.isFinite || total < 0) return;
      totals[projectionKey] = (total * 100).round() / 100;
      if (isFood == null) {
        choices.remove(projectionKey);
      } else {
        choices[projectionKey] = isFood;
      }
    }
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(
      confirmedTotals: totals,
      foodChoices: choices,
      clearFinishError: true,
    );
  }

  Future<void> _load({bool silent = false}) async {
    final generation = ++_generation;
    final scope = state.scope;
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    final repo = ref.read(northstarShoppingRepositoryProvider);
    if (!silent || !state.projection.hasValue) {
      state = state.copyWith(projection: const AsyncValue.loading());
    }
    try {
      final data = await repo.fetchProjection(workspaceId, scope);
      if (_disposed || generation != _generation) return;
      final live = {for (final i in data.items) i.projectionKey};
      final kept = state.selectedKeys.where(live.contains).toSet();
      state = state.copyWith(
        projection: AsyncValue.data(data),
        selectedKeys: kept,
        confirmedTotals: {
          for (final e in state.confirmedTotals.entries)
            if (kept.contains(e.key)) e.key: e.value,
        },
        foodChoices: {
          for (final e in state.foodChoices.entries)
            if (kept.contains(e.key)) e.key: e.value,
        },
      );
    } catch (error, stack) {
      if (_disposed || generation != _generation) return;
      final previous = state.projection.valueOrNull;
      // A failed background refresh keeps the list the user is looking at;
      // only a load with nothing to show becomes an error (with a retry).
      state = state.copyWith(
        projection:
            silent && previous != null
                ? AsyncValue.data(previous)
                : AsyncValue.error(error, stack),
      );
    }
  }

  /// Idempotency key per Need whose removal did not end cleanly: a retry after
  /// a timeout reuses it, so the backend answers "already cancelled" instead of
  /// treating it as a new request.
  final Map<String, String> _removeKeys = {};

  /// Removes ONE manual Need through the existing `remove_shopping_item`
  /// command - no second delete path. The backend alone decides whether the
  /// Need may be removed (an open manual Need that is the household's or the
  /// person's own; plan-derived Needs and other members' Needs are refused).
  ///
  /// After a real cancellation the list is re-read, so the entry disappears
  /// because the backend no longer reports it - never optimistically.
  Future<NorthstarRemoveOutcome> removeNeed(String needId) async {
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    final key = _removeKeys.putIfAbsent(needId, generateIdempotencyKey);
    final CommandExecutionResult result;
    try {
      result = await ref
          .read(commandRepositoryProvider)
          .execute(
            workspaceId,
            CommandExecuteRequest(
              intent: const CommandIntent(
                intentType: CommandIntentType.removeShoppingItem,
                confidence: CommandConfidence.high,
              ),
              context: CommandContext(
                surface: CommandSurface.shopping,
                focusedShoppingNeedId: needId,
              ),
              idempotencyKey: key,
              source: CommandSource.ui,
              confirmed: true,
            ),
          );
    } on ApiException catch (error) {
      return NorthstarRemoveFailed(error.message);
    } catch (_) {
      return const NorthstarRemoveFailed(
        'Der Eintrag konnte nicht entfernt werden.',
      );
    }
    _removeKeys.remove(needId);
    if (_disposed) {
      return result.executed
          ? NorthstarRemoved(replayed: result.replayed)
          : NorthstarRemoveRefused(
            _refusalText(result.preparation.resolutionReason),
          );
    }
    // Either way the backend may know something the list does not (the Need
    // was already gone, already bought): re-read it.
    await refresh();
    if (result.executed) {
      if (!_disposed) {
        unawaited(refreshAfterCommand(ref, CommandIntentType.removeShoppingItem));
      }
      return NorthstarRemoved(replayed: result.replayed);
    }
    return NorthstarRemoveRefused(
      _refusalText(result.preparation.resolutionReason),
    );
  }

  /// Confirms the ticked rows as one idempotent shopping trip.
  ///
  /// Returns `true` when the backend accepted it (including a replay).
  Future<bool> finish() async {
    if (state.finishing) return false;
    final items = state.selectedItems;
    if (items.isEmpty) return false;

    final scope = state.scope;
    final lines = [
      for (final i in items)
        NorthstarFinishLine.fromProjectionItem(
          i,
          confirmedLineTotal: state.confirmedTotals[i.projectionKey],
          isFood: state.foodChoices[i.projectionKey],
        ),
    ];
    final signature = jsonEncode([
      scope.wire,
      for (final l in lines) l.toJson(),
    ]);
    if (_finishKey == null || _finishSignature != signature) {
      _finishKey = generateIdempotencyKey();
      _finishSignature = signature;
    }
    final request = NorthstarFinishRequest(
      finishKey: _finishKey!,
      scope: scope,
      lines: lines,
    );

    state = state.copyWith(finishing: true, clearFinishError: true);
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    try {
      final result = await ref
          .read(northstarShoppingRepositoryProvider)
          .finishShopping(workspaceId, request);
      if (_disposed) return true;
      _finishKey = null;
      _finishSignature = null;
      state = state.copyWith(
        finishing: false,
        selectedKeys: const {},
        confirmedTotals: const {},
        foodChoices: const {},
        lastFinishReplayed: result.replayed,
        lastFinish: result,
      );
      await _load(silent: true);
      if (_disposed) return true;
      try {
        await refreshAfterShoppingFinish(ref);
      } catch (_) {
        // Secondary refresh only: Today / Inventory / Finance surface their
        // own error state; the accepted purchase must not be reported as failed.
      }
      return true;
    } catch (error) {
      if (_disposed) return false;
      // The key is kept on purpose: retrying the SAME basket is a replay,
      // never a second purchase.
      state = state.copyWith(
        finishing: false,
        finishError:
            error is ApiException
                ? error.message
                : 'Einkauf konnte nicht abgeschlossen werden.',
      );
      return false;
    }
  }
}
