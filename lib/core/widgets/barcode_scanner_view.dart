import 'dart:async';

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

class _BarcodeScannerViewState extends State<BarcodeScannerView>
    with WidgetsBindingObserver {
  /// Owned here (not by the plugin widget) so the torch can be offered. The
  /// price of owning it: this state starts/stops the camera with the app
  /// lifecycle itself and disposes it - the camera is never left running
  /// behind another app or after this view is gone.
  final MobileScannerController _controller = MobileScannerController();
  bool _handled = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Without camera permission there is nothing to stop or to restart (and
    // restarting would only re-raise the permission error).
    if (_disposed || !_controller.value.hasCameraPermission) return;
    switch (state) {
      case AppLifecycleState.resumed:
        if (!_handled) unawaited(_restart());
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        unawaited(_stop());
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _restart() async {
    try {
      await _controller.start();
    } catch (_) {
      // The plugin widget's own error surface reports a camera that cannot
      // be started; a failed restart must not throw into the framework.
    }
  }

  Future<void> _stop() async {
    try {
      await _controller.stop();
    } catch (_) {
      // Already stopped or disposed: nothing left to release.
    }
  }

  void _handleCapture(BarcodeCapture capture) {
    // One code per view, and never after the view is gone: the camera keeps
    // delivering frames for a moment, a second callback must not start a
    // second lookup or a second navigation.
    if (_handled || _disposed || !mounted) return;
    final barcodes = capture.barcodes;
    if (barcodes.isEmpty) return;
    final code = barcodes.first.rawValue;
    if (code == null || code.isEmpty) return;
    _handled = true;
    unawaited(_stop());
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
            controller: _controller,
            onDetect: _handleCapture,
            errorBuilder:
                (context, error, child) =>
                    _ScannerErrorView(error: error, onCancel: widget.onCancel),
          ),
          const _ScannerFrameOverlay(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _RoundButton(
                    key: const Key('scanner-close'),
                    icon: Icons.close_rounded,
                    tooltip: 'Scanner schließen',
                    onTap: widget.onCancel,
                  ),
                  const Spacer(),
                  ValueListenableBuilder<MobileScannerState>(
                    valueListenable: _controller,
                    builder: (context, value, _) {
                      // Only offered where the device really has a torch.
                      if (value.torchState == TorchState.unavailable) {
                        return const SizedBox.shrink();
                      }
                      final on = value.torchState == TorchState.on;
                      return _RoundButton(
                        key: const Key('scanner-torch'),
                        icon:
                            on
                                ? Icons.flash_on_rounded
                                : Icons.flash_off_rounded,
                        tooltip: on ? 'Licht ausschalten' : 'Licht einschalten',
                        onTap: () => unawaited(_toggleTorch()),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          const Align(
            alignment: Alignment(0, 0.62),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: Spacing.xxl),
              child: Text(
                'Barcode oder QR-Code in den Rahmen halten',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(blurRadius: 6)],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleTorch() async {
    if (_disposed) return;
    try {
      await _controller.toggleTorch();
    } catch (_) {
      // A torch that cannot be switched is not worth interrupting a scan.
    }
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

/// A 48 px round control on the camera surface (close, torch).
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, color: Colors.white),
          ),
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
