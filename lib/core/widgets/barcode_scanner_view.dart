import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../design/spacing.dart';
import '../theme/app_colors.dart';

/// Builds the camera scan surface. A seam only: production always renders the
/// one [BarcodeScannerView] (the single scanner engine - barcode AND QR);
/// tests substitute a camera-free stand-in that emits a decoded string.
typedef BarcodeScannerBuilder =
    Widget Function(ValueChanged<String> onDetect, VoidCallback onCancel);

final barcodeScannerBuilderProvider = Provider<BarcodeScannerBuilder>(
  (ref) =>
      (onDetect, onCancel) =>
          BarcodeScannerView(onDetect: onDetect, onCancel: onCancel),
);

/// The reusable camera scan surface for SPEC-011B Phase 2.
///
/// Isolates every `mobile_scanner`-specific call in one file so a future
/// package-version bump only ever touches this widget, never a feature
/// screen. Feature code only ever sees [onDetect] (a raw code string) and
/// [onCancel] — it never imports `mobile_scanner` itself.
///
/// This widget is a pure camera → code boundary. It does **not** call the
/// backend and does **not** create any log — that happens one step later,
/// in the caller's confirmation UI (kept as two separate widgets/boundaries
/// per the Phase 2 scanner spec).
class BarcodeScannerView extends StatefulWidget {
  const BarcodeScannerView({
    super.key,
    required this.onDetect,
    required this.onCancel,
  });

  /// Called once with the first successfully decoded code. The caller is
  /// responsible for pausing/dismissing the scanner afterwards — this
  /// widget does not auto-close so a caller mid-lookup can show a loading
  /// state over the frozen camera frame if it wants to.
  final ValueChanged<String> onDetect;

  final VoidCallback onCancel;

  @override
  State<BarcodeScannerView> createState() => _BarcodeScannerViewState();
}

class _BarcodeScannerViewState extends State<BarcodeScannerView> {
  bool _handled = false;

  void _handleCapture(BarcodeCapture capture) {
    if (_handled) return;
    final barcodes = capture.barcodes;
    if (barcodes.isEmpty) return;
    final code = barcodes.first.rawValue;
    if (code == null || code.isEmpty) return;
    _handled = true;
    widget.onDetect(code);
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            onDetect: _handleCapture,
            errorBuilder:
                (context, error, child) =>
                    _ScannerErrorView(error: error, onCancel: widget.onCancel),
          ),
          _ScannerFrameOverlay(),
          Positioned(
            top: Spacing.lg,
            left: Spacing.lg,
            child: _CloseButton(onTap: widget.onCancel),
          ),
        ],
      ),
    );
  }
}

/// A restrained viewfinder frame — the only decorative element on the
/// camera surface. No scanning-line animation spam, matching the "one
/// action = one clear visual response" motion rule.
class _ScannerFrameOverlay extends StatelessWidget {
  const _ScannerFrameOverlay();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 240,
        height: 240,
        decoration: BoxDecoration(
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.85),
            width: 2,
          ),
          borderRadius: BorderRadius.circular(24),
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.4),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: Icon(Icons.close_rounded, color: Colors.white),
        ),
      ),
    );
  }
}

/// Distinguishes the two real failure states `mobile_scanner` can report —
/// no camera permission, and no usable camera hardware at all — so the
/// caller never has to guess from a generic error string.
class _ScannerErrorView extends StatelessWidget {
  const _ScannerErrorView({required this.error, required this.onCancel});

  final MobileScannerException error;
  final VoidCallback onCancel;

  bool get _isPermissionDenied =>
      error.errorCode == MobileScannerErrorCode.permissionDenied;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title =
        _isPermissionDenied
            ? 'Kamerazugriff verweigert'
            : 'Kamera nicht verfügbar';
    final message =
        _isPermissionDenied
            ? 'POLAWARE braucht Kamerazugriff, um Barcodes zu scannen. Bitte in '
                'den Geräte-Einstellungen erlauben.'
            : 'Auf diesem Gerät konnte keine Kamera gestartet werden.';

    return ColoredBox(
      color: AppColors.background,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(Spacing.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _isPermissionDenied
                    ? Icons.no_photography_rounded
                    : Icons.videocam_off_rounded,
                size: 40,
                color: AppColors.textMuted,
              ),
              const SizedBox(height: Spacing.md),
              Text(
                title,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Spacing.xs),
              Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.textMuted,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Spacing.lg),
              OutlinedButton(
                onPressed: onCancel,
                child: const Text('Schließen'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
