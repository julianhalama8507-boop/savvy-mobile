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
    this.finishing = false,
    this.finishError,
    this.lastFinishReplayed = false,
  });

  final NorthstarShoppingScope scope;
  final AsyncValue<NorthstarShoppingProjection> projection;

  /// `projection_key`s of the rows the user ticked for this trip.
  final Set<String> selectedKeys;
  final bool finishing;
  final String? finishError;
  final bool lastFinishReplayed;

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
    bool? finishing,
    String? finishError,
    bool clearFinishError = false,
    bool? lastFinishReplayed,
  }) => NorthstarShoppingState(
    scope: scope ?? this.scope,
    projection: projection ?? this.projection,
    selectedKeys: selectedKeys ?? this.selectedKeys,
    finishing: finishing ?? this.finishing,
    finishError: clearFinishError ? null : (finishError ?? this.finishError),
    lastFinishReplayed: lastFinishReplayed ?? this.lastFinishReplayed,
  );
}

final northstarShoppingControllerProvider = NotifierProvider.autoDispose<
  NorthstarShoppingController,
  NorthstarShoppingState
>(NorthstarShoppingController.new);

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
    Future.microtask(() => _load());
    return const NorthstarShoppingState(
      scope: NorthstarShoppingScope.personal,
      projection: AsyncValue.loading(),
    );
  }

  Future<void> refresh() => _load(silent: true);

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
    if (!next.remove(projectionKey)) next.add(projectionKey);
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(selectedKeys: next, clearFinishError: true);
  }

  void clearSelection() {
    _finishKey = null;
    _finishSignature = null;
    state = state.copyWith(selectedKeys: const {}, clearFinishError: true);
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
      for (final i in items) NorthstarFinishLine.fromProjectionItem(i),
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
        lastFinishReplayed: result.replayed,
      );
      await _load(silent: true);
      if (_disposed) return true;
      try {
        await refreshAfterShoppingFinish(ref);
      } catch (_) {
        // Secondary refresh only: Today / Inventory surface their own error
        // state; the accepted purchase must not be reported as failed.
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
