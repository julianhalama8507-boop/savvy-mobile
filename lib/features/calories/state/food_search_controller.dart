import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/network/api_exception.dart';
import '../data/food_catalog_repository.dart';
import '../models/food_search_models.dart';

/// Minimum characters before a search actually fires — matches the
/// backend's own `validate_search_query` floor
/// (`savvy/domain/products/usda_provider.py`), so a too-short query never
/// even reaches the network layer.
const int minFoodSearchQueryLength = 2;

const Duration _debounceDuration = Duration(milliseconds: 400);

enum FoodSearchStatus { idle, loading, data, noMatch, unavailable, error }

class FoodSearchState {
  const FoodSearchState({
    this.status = FoodSearchStatus.idle,
    this.query = '',
    this.results = const [],
    this.errorMessage,
  });

  final FoodSearchStatus status;
  final String query;
  final List<FoodSearchResult> results;
  final String? errorMessage;

  FoodSearchState copyWith({
    FoodSearchStatus? status,
    String? query,
    List<FoodSearchResult>? results,
    String? errorMessage,
    bool clearError = false,
  }) {
    return FoodSearchState(
      status: status ?? this.status,
      query: query ?? this.query,
      results: results ?? this.results,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Debounced, backend-driven food search (SPEC-015C).
///
/// Two independent guards against a slower earlier response overwriting a
/// newer one: the previous request's [CancelToken] is cancelled before a
/// new one starts, AND a monotonically increasing generation counter is
/// checked before any response is applied to state — so even a response
/// that already left the network layer before cancellation took effect
/// can never land out of order.
///
/// A `Timer`-based debounce is the right call here specifically because
/// this is type-ahead search, not the AI chat's explicit-submit case
/// (`ai_controller.dart` documents why it avoids one for THAT case): firing
/// once per pause in typing is exactly the wanted behavior for search, not
/// an unwanted delayed action.
class FoodSearchController extends AutoDisposeNotifier<FoodSearchState> {
  Timer? _debounce;
  CancelToken? _cancelToken;
  int _generation = 0;

  @override
  FoodSearchState build() {
    ref.onDispose(() {
      _debounce?.cancel();
      _cancelToken?.cancel('Suche geschlossen.');
    });
    return const FoodSearchState();
  }

  /// Called on every keystroke. Debounces, then searches — unless the
  /// trimmed query is below [minFoodSearchQueryLength], in which case any
  /// pending search is cancelled and the state returns to idle rather than
  /// showing a spurious "no match".
  void onQueryChanged(String rawQuery) {
    _debounce?.cancel();
    state = state.copyWith(query: rawQuery);

    final trimmed = rawQuery.trim();
    if (trimmed.length < minFoodSearchQueryLength) {
      _cancelToken?.cancel('Suchbegriff zu kurz.');
      _generation++; // invalidate any in-flight response too
      state = state.copyWith(status: FoodSearchStatus.idle, results: const []);
      return;
    }

    _debounce = Timer(_debounceDuration, () => _runSearch(trimmed));
  }

  Future<void> _runSearch(String query) async {
    _cancelToken?.cancel('Neue Suche gestartet.');
    final token = CancelToken();
    _cancelToken = token;
    final generation = ++_generation;

    state = state.copyWith(status: FoodSearchStatus.loading, clearError: true);

    try {
      final results = await ref.read(foodCatalogRepositoryProvider).search(
            ref.read(activeWorkspaceIdProvider),
            query,
            cancelToken: token,
          );
      if (generation != _generation) return; // superseded by a newer search
      state = state.copyWith(
        status: results.isEmpty ? FoodSearchStatus.noMatch : FoodSearchStatus.data,
        results: results,
      );
    } on ApiException catch (e) {
      if (generation != _generation) return;
      if (e.isCancelled) return; // we cancelled this ourselves — not an error
      state = state.copyWith(
        status: e.statusCode == 503 ? FoodSearchStatus.unavailable : FoodSearchStatus.error,
        results: const [],
        errorMessage: e.message,
      );
    } catch (e) {
      if (generation != _generation) return;
      state = state.copyWith(
        status: FoodSearchStatus.error,
        results: const [],
        errorMessage: 'Suche fehlgeschlagen: $e',
      );
    }
  }

  void reset() {
    _debounce?.cancel();
    _cancelToken?.cancel('Suche zurückgesetzt.');
    _generation++;
    state = const FoodSearchState();
  }
}

final foodSearchControllerProvider =
    AutoDisposeNotifierProvider<FoodSearchController, FoodSearchState>(
        FoodSearchController.new);
