import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/northstar_shopping_models.dart';

/// Repository for the Northstar Shopping surface (backend Phase 4.5).
///
/// Consumes ONLY these two endpoints — never the legacy `ShoppingListItem`
/// routes:
///  * `GET  /shopping/{ws}/northstar/projection?scope=personal|household`
///  * `POST /shopping/{ws}/northstar/finish`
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
}

final northstarShoppingRepositoryProvider =
    Provider<NorthstarShoppingRepository>(
      (ref) => NorthstarShoppingRepository(ref.watch(apiClientProvider)),
    );
