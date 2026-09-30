import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/purchase_draft.dart';

/// SPEC-024: the ONLY two backend calls the unified Purchase Capture flow
/// ever makes. Receipt extraction is read-only candidate generation
/// (`/ai/{ws}/receipt-draft/extract`); confirmation is the pre-existing
/// canonical Purchase command (`/purchases/{ws}`, unchanged by this SPEC).
/// Barcode input reuses the existing product-lookup endpoint via
/// `IntegrationsRepository.lookupBarcode` — no new call for it here.
/// Receive budget for the receipt-extraction upload — above the backend's
/// 30 s vision timeout so the server, not the client, decides when it gives up.
const Duration receiptExtractionReceiveTimeout = Duration(seconds: 45);

class PurchasesRepository {
  PurchasesRepository(this._client);

  final ApiClient _client;

  /// Uploads one receipt photo for extraction. Never retried automatically
  /// — a caller that wants another attempt makes a deliberate new call,
  /// exactly like the existing Kitchen Audit gateway contract.
  Future<ReceiptDraftResult> extractReceiptDraft(
    String workspaceId, {
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    final json = await _client.postMultipartFile(
      '/ai/$workspaceId/receipt-draft/extract',
      bytes: bytes,
      filename: filename,
      contentType: contentType,
      // Vision extraction of a real receipt photo takes >10 s (the backend
      // allows it up to 30 s); the app-wide 12 s receive timeout would cut
      // it off. Keep a margin above the backend's own limit.
      receiveTimeout: receiptExtractionReceiveTimeout,
    );
    return ReceiptDraftResult.fromJson(json);
  }

  /// Read-only prefill for a receipt under review: remembered names/package
  /// sizes (this workspace's own confirmed corrections, or the local barcode
  /// catalog) and an expiry ESTIMATE per line. Returns one hit per input
  /// line, in order.
  Future<List<ReceiptMemoryHit>> lookupReceiptMemory(
    String workspaceId, {
    String? merchant,
    required List<PurchaseDraftLine> lines,
  }) async {
    final json = await _client.postObject(
      '/purchases/$workspaceId/receipt-memory/lookup',
      body: {
        if (merchant != null && merchant.trim().isNotEmpty) 'merchant': merchant.trim(),
        'purchased_on': DateTime.now().toIso8601String().split('T').first,
        'lines': [
          for (final l in lines)
            {
              'receipt_label': l.receiptLabel,
              if (l.barcode != null && l.barcode!.isNotEmpty) 'barcode': l.barcode,
              if (l.itemName != null && l.itemName!.trim().isNotEmpty)
                'item_name': l.itemName!.trim(),
              if (l.storageLocation != null) 'storage_location': l.storageLocation,
            },
        ],
      },
    );
    return (json['lines'] as List<dynamic>? ?? const [])
        .map((e) => ReceiptMemoryHit.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Confirms a reviewed [PurchaseDraft] via the canonical, pre-existing
  /// `POST /purchases/{workspace_id}` — the one and only place any of the
  /// three input methods (receipt/barcode/manual) ever creates real
  /// Inventory/Shopping-fulfillment/Finance truth.
  Future<PurchaseConfirmResult> confirmPurchase(
    String workspaceId,
    PurchaseDraft draft,
  ) async {
    final json = await _client.postObject(
      '/purchases/$workspaceId',
      body: draft.toConfirmRequestJson(),
    );
    return PurchaseConfirmResult.fromJson(json);
  }
}

final purchasesRepositoryProvider = Provider<PurchasesRepository>(
  (ref) => PurchasesRepository(ref.watch(apiClientProvider)),
);
