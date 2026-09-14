import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// Which SPEC-003 scan flow the placeholder sheet represents.
///
/// SPEC-024: this static placeholder is no longer wired to any UI entry
/// point — real receipt-photo capture now lives in
/// `purchases/widgets/purchase_capture_screen.dart` (and real barcode
/// capture also moved there, onto the canonical Purchase command; see
/// `barcode_purchase_sheet.dart`'s own docstring). Left in place
/// unreferenced rather than deleted; a later cleanup SPEC can remove it.
enum ScanMode {
  barcode(
    icon: Icons.qr_code_scanner_rounded,
    title: 'Barcode scannen',
    subtitle: 'ToGo Manual Override',
    description:
        'Scanne den Barcode eines Produkts, um es sofort als Einkauf zu '
        'erfassen — ohne Liste, ohne Tippen. Die Kamera-Anbindung folgt '
        'im nächsten Release.',
  ),
  receiptOcr(
    icon: Icons.receipt_long_rounded,
    title: 'Kassenbon scannen',
    subtitle: 'Supermarkt-Haul per OCR',
    description:
        'Fotografiere deinen Kassenbon — POLAWARE liest alle Positionen aus, '
        'überträgt sie in den Kühlschrank und bucht sie als Inventar-Asset. '
        'Die OCR-Kamera-Anbindung folgt im nächsten Release.',
  );

  const ScanMode({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String description;
}

/// Opens the clean, styled placeholder modal for the future camera wiring
/// (SPEC-003, Deliverable 2 — Header/Footer summary action icons).
Future<void> showScanPlaceholderSheet(BuildContext context, ScanMode mode) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => ScanPlaceholderSheet(mode: mode),
  );
}

class ScanPlaceholderSheet extends StatelessWidget {
  const ScanPlaceholderSheet({super.key, required this.mode});

  final ScanMode mode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                gradient: AppColors.accentGradient,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(mode.icon, color: Colors.white, size: 26),
            ),
            const SizedBox(height: 16),
            Text(mode.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(
              mode.subtitle,
              style: theme.textTheme.labelMedium,
            ),
            const SizedBox(height: 12),
            Text(
              mode.description,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              height: 160,
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.photo_camera_outlined,
                      size: 36, color: AppColors.textMuted),
                  const SizedBox(height: 8),
                  Text(
                    'Kamera-Vorschau',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Schließen'),
            ),
          ],
        ),
      ),
    );
  }
}
