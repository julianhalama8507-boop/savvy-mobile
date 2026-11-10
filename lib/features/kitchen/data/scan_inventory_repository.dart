import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/inventory_models.dart';

/// The two calls the scan-to-log flow adds to Inventory (FPD-01 rule 2):
///  * `GET  /inventory/{ws}/match`   - READ-ONLY candidates for "Ist das aus
///    deinem Vorrat?"; changes nothing;
///  * `POST /inventory/{ws}/{id}/consume` WITH an idempotency key - the explicit,
///    confirmed deduction; the same confirmation sent twice deducts once.
///
/// A separate class on purpose: [InventoryRepository] and its contract stay
/// untouched, so the Kitchen screen and its fakes are unaffected.
class ScanInventoryRepository {
  const ScanInventoryRepository(this._client);

  final ApiClient _client;

  Future<List<InventoryMatchCandidate>> matchScannedProduct(
    String workspaceId, {
    String? barcode,
    String? name,
  }) async {
    final json = await _client.getObject(
      '/inventory/$workspaceId/match',
      query: {
        if (barcode != null) 'barcode': barcode,
        if (name != null && name.trim().isNotEmpty) 'name': name,
      },
    );
    final raw = json['candidates'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(InventoryMatchCandidate.fromJson)
        .toList(growable: false);
  }

  Future<ConsumeResult> consumeConfirmed(
    String workspaceId,
    int itemId,
    double amount, {
    required String idempotencyKey,
  }) async {
    final json = await _client.postObject(
      '/inventory/$workspaceId/$itemId/consume',
      body: {'amount': amount, 'idempotency_key': idempotencyKey},
    );
    return ConsumeResult.fromJson(json);
  }
}

final scanInventoryRepositoryProvider = Provider<ScanInventoryRepository>(
  (ref) => ScanInventoryRepository(ref.watch(apiClientProvider)),
);
