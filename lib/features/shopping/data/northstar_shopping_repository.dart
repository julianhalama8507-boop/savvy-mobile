import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/northstar_shopping_models.dart';

/// Repository for the Northstar Shopping surface (backend Phase 4.5).
///
/// Consumes ONLY these endpoints — never the legacy `ShoppingListItem`
/// routes:
///  * `GET  /shopping/{ws}/northstar/projection?scope=personal|household`
///  * `POST /shopping/{ws}/northstar/finish`
///  * `POST /shopping/{ws}/needs` (Quick Add of a household Need)
class NorthstarShoppingRepository {
  const NorthstarShoppingRepository(this._client);

  final ApiClient _client;

  Future<NorthstarShoppingProjection> fetchProjection(
    String workspaceId,
    NorthstarShoppingScope scope,
  ) async {
    final json = await _client.getObject(
      '/shopping/$workspaceId/northstar/projection',
      query: {'scope': scope.wire},
    );
    return NorthstarShoppingProjection.fromJson(json);
  }

  Future<NorthstarFinishResult> finishShopping(
    String workspaceId,
    NorthstarFinishRequest request,
  ) async {
    final json = await _client.postObject(
      '/shopping/$workspaceId/northstar/finish',
      body: request.toJson(),
    );
    return NorthstarFinishResult.fromJson(json);
  }

  /// Quick Add: ONE manual, household-owned Need. [idempotencyKey] must be
  /// the SAME value across retries of the same save attempt - the backend
  /// then returns the Need it already created (`replayed: true`) instead of a
  /// second one. [estimatedTotalPrice] is the person's own estimate for the
  /// whole amount (optional): it is display-only and is never booked as a
  /// purchase, an expense or an Inventory value.
  Future<NorthstarManualNeed> createManualNeed(
    String workspaceId, {
    required String itemName,
    required double amount,
    required String unit,
    required String idempotencyKey,
    double? estimatedTotalPrice,
  }) async {
    final json = await _client.postObject(
      '/shopping/$workspaceId/needs',
      body: {
        'item_name': itemName,
        'amount': amount,
        'unit': unit,
        'idempotency_key': idempotencyKey,
        if (estimatedTotalPrice != null)
          'estimated_total_price': estimatedTotalPrice,
      },
    );
    return NorthstarManualNeed.fromJson(json);
  }
}

final northstarShoppingRepositoryProvider =
    Provider<NorthstarShoppingRepository>(
      (ref) => NorthstarShoppingRepository(ref.watch(apiClientProvider)),
    );
