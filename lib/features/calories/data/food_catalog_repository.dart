import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/food_search_models.dart';

/// Repository for `savvy/domain/products/router.py`'s search/detail
/// routes — the backend's only door to any food-catalog provider (BLS
/// local search primary, USDA fallback; SPEC-015C BLS integration). No
/// API key or dataset ever lives in this client; the backend resolves and
/// normalizes everything, and this app never learns which provider
/// answered beyond the already-optional [FoodSearchResult.provider] field.
///
/// This is deliberately a separate repository from [CaloriesRepository]:
/// it mirrors the backend's own domain split — Products owns provider
/// search/detail, Nutrition (via `CaloriesRepository.logFromFood`) owns
/// the actual log command.
class FoodCatalogRepository {
  const FoodCatalogRepository(this._client);

  final ApiClient _client;

  /// Ranked, provider-neutral search results for [query] — may come from
  /// BLS (primary, German) or USDA (fallback), indistinguishable in shape.
  /// An empty list is a normal "no match", not an error. [cancelToken]
  /// lets the search controller cancel a superseded in-flight request.
  Future<List<FoodSearchResult>> search(
    String workspaceId,
    String query, {
    CancelToken? cancelToken,
  }) async {
    final json = await _client.getList(
      '/products/$workspaceId/search',
      query: {'query': query},
      cancelToken: cancelToken,
    );
    return json
        .map((e) => FoodSearchResult.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// Authoritative-at-fetch-time detail for one selected search result —
  /// called only after selection, never for every search result. Backend
  /// exposes one detail route per provider
  /// (`/foods/bls/{code}`, `/foods/usda/{fdc_id}`) — [provider] picks
  /// which one, taken directly from the selected [FoodSearchResult], so
  /// this app never hardcodes an assumption about which provider answered
  /// a given search.
  Future<FoodDetail> getDetail(
    String workspaceId,
    String provider,
    String externalId,
  ) async {
    final path = switch (provider) {
      'bls' => '/products/$workspaceId/foods/bls/$externalId',
      'usda' => '/products/$workspaceId/foods/usda/$externalId',
      _ => throw ArgumentError('Unsupported food-catalog provider: $provider'),
    };
    final json = await _client.getObject(path);
    return FoodDetail.fromJson(json);
  }
}

final foodCatalogRepositoryProvider = Provider<FoodCatalogRepository>(
  (ref) => FoodCatalogRepository(ref.watch(apiClientProvider)),
);
