import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/cross_world_refresh.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../auth/state/session_controller.dart';
import '../data/northstar_shopping_repository.dart';
import '../models/northstar_shopping_models.dart';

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
    // Un-ticking a row drops its confirmed price with it.
    if (next.remove(projectionKey)) {
      totals.remove(projectionKey);
    } else {
      next.add(projectionKey);
    }
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(
      selectedKeys: next,
      confirmedTotals: totals,
      clearFinishError: true,
    );
  }

  void clearSelection() {
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(
      selectedKeys: const {},
      confirmedTotals: const {},
      clearFinishError: true,
    );
  }

  /// Records (or with `null` removes) what the user confirmed they paid for a
  /// ticked row. Ignored for rows that are not ticked or while finishing; a
  /// negative or non-finite amount is never stored.
  void setConfirmedTotal(String projectionKey, double? total) {
    if (state.finishing || !state.selectedKeys.contains(projectionKey)) return;
    final totals = {...state.confirmedTotals};
    if (total == null) {
      totals.remove(projectionKey);
    } else {
      if (!total.isFinite || total < 0) return;
      totals[projectionKey] = (total * 100).round() / 100;
    }
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(confirmedTotals: totals, clearFinishError: true);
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
