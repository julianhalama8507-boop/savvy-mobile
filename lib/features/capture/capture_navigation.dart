import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../availability/state/availability_controller.dart';
import '../finance/state/finance_controller.dart';
import '../kitchen/state/inventory_controller.dart';
import '../purchases/state/purchase_draft_controller.dart';
import '../purchases/widgets/barcode_capture_flow.dart';
import '../purchases/widgets/purchase_capture_screen.dart';
import '../shopping/state/northstar_shopping_controller.dart';
import '../today/state/today_controller.dart';

/// Opens the OS settings page of this app (the recovery path of a denied
/// microphone permission). Overridable in tests; the production seam reuses
/// the app's one native "open app settings" bridge.
final appSettingsOpenerProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => ref.read(calendarAvailabilityAdapterProvider).openAppSettings(),
);

/// Captured purchases were confirmed by the backend; afterwards every surface
/// they can have changed is re-read (only the RESIDENT controllers - nothing
/// is ever spun up for a refresh): Shopping demand, Today, Inventory and
/// Finance (a purchase books an expense).
Future<void> refreshAfterCapture(ProviderContainer container) async {
  Future<void> safely(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Secondary refresh only: each controller surfaces its own error state.
    }
  }

  await Future.wait([
    if (container.exists(northstarShoppingControllerProvider))
      safely(
        () =>
            container
                .read(northstarShoppingControllerProvider.notifier)
                .refresh(),
      ),
    if (container.exists(todayControllerProvider))
      safely(() => container.read(todayControllerProvider.notifier).refresh()),
    if (container.exists(inventoryControllerProvider))
      safely(
        () => container.read(inventoryControllerProvider.notifier).refresh(),
      ),
    if (container.exists(financeControllerProvider))
      safely(
        () => container.read(financeControllerProvider.notifier).refresh(),
      ),
  ]);
}

/// The right-hand entry: the existing purchase/receipt capture flow.
///
/// [reconcileWithPurchaseId]: the capture is the receipt of that already
/// existing purchase (a just finished shopping trip) - see
/// [PurchaseCaptureScreen].
Future<void> openReceiptCapture(
  BuildContext context, {
  ImageSource? initialPhoto,
  String? reconcileWithPurchaseId,
}) => openReceiptCaptureOn(
  Navigator.of(context),
  ProviderScope.containerOf(context),
  initialPhoto: initialPhoto,
  reconcileWithPurchaseId: reconcileWithPurchaseId,
);

/// [openReceiptCapture] for a caller that outlives its own widget (a snackbar
/// action): the navigator and the container are captured while the widget is
/// still mounted.
Future<void> openReceiptCaptureOn(
  NavigatorState navigator,
  ProviderContainer container, {
  ImageSource? initialPhoto,
  String? reconcileWithPurchaseId,
}) async {
  await navigator.push<void>(
    MaterialPageRoute(
      builder:
          (_) => PurchaseCaptureScreen(
            initialPhoto: initialPhoto,
            reconcileWithPurchaseId: reconcileWithPurchaseId,
          ),
    ),
  );
  await refreshAfterCapture(container);
}

/// Barcode / QR scanning through the ONE existing scanner. A scanned line lands
/// in the shared purchase draft; the user then reviews and confirms it in the
/// same capture screen (nothing is written by the scan itself).
Future<void> openScanCapture(BuildContext context) async {
  final container = ProviderScope.containerOf(context);
  await startBarcodeCaptureFlow(context);
  if (!context.mounted) return;
  final hasLines =
      container.read(purchaseDraftControllerProvider).draft.lines.isNotEmpty;
  if (hasLines) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const PurchaseCaptureScreen()),
    );
  }
  await refreshAfterCapture(container);
}
