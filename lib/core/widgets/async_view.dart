import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/api_exception.dart';
import '../theme/app_colors.dart';

/// Renders an [AsyncValue] with the mandated production states:
///  * loading → centered [CircularProgressIndicator],
///  * error   → clean error card with a retry button,
///  * data    → [builder].
///
/// There are deliberately no dummy-data fallbacks (Execution Rule 1).
class AsyncView<T> extends StatelessWidget {
  const AsyncView({
    super.key,
    required this.value,
    required this.builder,
    required this.onRetry,
    this.loadingBuilder,
    this.skipError = false,
  });

  final AsyncValue<T> value;
  final Widget Function(BuildContext context, T data) builder;
  final VoidCallback onRetry;

  /// Optional override for the loading surface. Defaults to a centered
  /// spinner; pass this to swap in a screen-specific loading treatment
  /// (e.g. [AppGate]'s POL-57 branded session-loading reveal) without
  /// changing every other [AsyncView] caller.
  final Widget Function(BuildContext context)? loadingBuilder;

  /// POL-57 Phase 3: when true, an [AsyncError] that still carries a
  /// previous value (see [AsyncValue.copyWithPrevious]) renders [builder]
  /// with that previous value instead of the generic error/retry card.
  ///
  /// [AppGate] sets this on its session gate so a failed login/register
  /// attempt — which always has a previous, unauthenticated value to fall
  /// back to — never blows away the screen the user was actually on; the
  /// caller is expected to surface that error inline itself (see
  /// `AccountStepView`). A genuine session error with no previous value
  /// (`hasValue == false`, e.g. the very first, never-yet-resolved session)
  /// still renders the error/retry card regardless of this flag — see
  /// [AsyncValue.when]'s own `hasError && (!hasValue || !skipError)` rule.
  final bool skipError;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      skipError: skipError,
      loading: () =>
          loadingBuilder?.call(context) ??
          const Center(child: CircularProgressIndicator()),
      error: (error, _) => ErrorRetryView(error: error, onRetry: onRetry),
      data: (data) => builder(context, data),
    );
  }
}

/// Full error state with human-readable message + retry CTA.
class ErrorRetryView extends StatelessWidget {
  const ErrorRetryView({super.key, required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final api = error is ApiException ? error as ApiException : null;
    final title = (api?.isConnectionError ?? false)
        ? 'Backend nicht erreichbar'
        : 'Etwas ist schiefgelaufen';
    final message = api?.message ?? 'Unerwarteter Fehler: $error';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_rounded,
                    size: 40, color: AppColors.error),
                const SizedBox(height: 14),
                Text(title,
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                  message,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: AppColors.textMuted),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Erneut versuchen'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
