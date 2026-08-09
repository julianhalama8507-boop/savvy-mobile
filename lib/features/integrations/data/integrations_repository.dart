import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/integration_models.dart';

/// Repository for `savvy/domain/products/router.py` — the backend's only
/// door to third-party product data. No credentials ever live in this
/// client; the backend resolves the barcode against OpenFoodFacts and
/// returns a pre-shaped, key-free result.
///
/// This previously called `savvy/api/v1/routers/integrations.py`, which is
/// dead code — never mounted in `savvy/main.py` since the SPEC-011A
/// backend rewrite. `GET /products/{workspace_id}/lookup` is the real, live
/// replacement, verified against the backend's actual router registration.
class IntegrationsRepository {
  const IntegrationsRepository(this._client);

  final ApiClient _client;

  /// Resolves a scanned barcode. `found: false` (HTTP 200) is a normal scan
  /// outcome — not every product is in the upstream database — so callers
  /// must branch on [ProductLookupResult.found], not on an exception.
  Future<ProductLookupResult> lookupBarcode(
    String workspaceId,
    String barcode,
  ) async {
    final json = await _client.getObject(
      '/products/$workspaceId/lookup',
      query: {'barcode': barcode},
    );
    return ProductLookupResult.fromJson(json);
  }
}

final integrationsRepositoryProvider = Provider<IntegrationsRepository>(
  (ref) => IntegrationsRepository(ref.watch(apiClientProvider)),
);
