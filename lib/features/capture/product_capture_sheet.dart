import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_colors.dart';
import 'capture_navigation.dart';

enum ProductCaptureChoice { scan, photo }

/// The single left-hand entry of the capture zone: ONE lightweight chooser in
/// front of the existing implementations - the barcode/QR scanner and the
/// photo capture. No scanner engine of its own.
Future<void> showProductCaptureSheet(BuildContext context) async {
  final choice = await showModalBottomSheet<ProductCaptureChoice>(
    context: context,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const _ProductCaptureSheet(),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case ProductCaptureChoice.scan:
      await openScanCapture(context);
    case ProductCaptureChoice.photo:
      await openReceiptCapture(context, initialPhoto: ImageSource.camera);
  }
}

class _ProductCaptureSheet extends StatelessWidget {
  const _ProductCaptureSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Produkt erfassen',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            key: const Key('product-capture-scan'),
            leading: const Icon(Icons.qr_code_scanner_rounded),
            title: const Text('Barcode oder QR-Code scannen'),
            subtitle: const Text(
              'Das Produkt wird nachgeschlagen, du prüfst es.',
            ),
            onTap: () => Navigator.of(context).pop(ProductCaptureChoice.scan),
          ),
          ListTile(
            key: const Key('product-capture-photo'),
            leading: const Icon(Icons.photo_camera_rounded),
            title: const Text('Produkt fotografieren'),
            subtitle: const Text(
              'Foto von Packung oder Etikett – du prüfst das Ergebnis.',
            ),
            onTap: () => Navigator.of(context).pop(ProductCaptureChoice.photo),
          ),
        ],
      ),
    );
  }
}
