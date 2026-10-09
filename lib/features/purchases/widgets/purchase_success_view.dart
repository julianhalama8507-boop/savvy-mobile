import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/purchase_draft.dart';

/// The post-confirm consequence summary. Every line here is derived
/// directly from the backend's real [PurchaseConfirmResult] — never an
/// optimistic guess (SPEC-024 success_experience: "Never show
/// optimistic/fabricated Finance or Shopping claims").
class PurchaseSuccessView extends StatelessWidget {
  const PurchaseSuccessView({super.key, required this.result, required this.onDone});

  final PurchaseConfirmResult result;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: const BoxDecoration(
                  color: AppColors.success,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_rounded, color: Colors.white, size: 40),
              ),
              const SizedBox(height: 20),
              Text(
                result.reconciled
                    ? 'Mit deinem Einkauf abgeglichen'
                    : 'Kauf bestätigt',
                key: const Key('purchase-success-title'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              if (result.merchant != null) ...[
                const SizedBox(height: 4),
                Text(result.merchant!, style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted)),
              ],
              const SizedBox(height: 28),
              if (result.reconciled)
                // The goods were acquired when the trip was finished: the
                // receipt added prices and details, nothing was added twice.
                const _SummaryRow(
                  icon: Icons.verified_rounded,
                  text: 'Nichts doppelt gebucht – Preise und Details ergänzt',
                )
              else
                _SummaryRow(
                  icon: Icons.kitchen_rounded,
                  text: '${result.inventoryItemsCreated} Artikel in deiner Küche',
                ),
              if (result.quantityCorrectedCount > 0)
                // The receipt proved a different quantity than the trip booked:
                // the backend already moved the stock by the difference.
                _SummaryRow(
                  key: const Key('purchase-success-quantity-corrected'),
                  icon: Icons.scale_rounded,
                  text:
                      result.quantityCorrectedCount == 1
                          ? 'Vorrat bei 1 Artikel an die Menge vom Bon angepasst'
                          : 'Vorrat bei ${result.quantityCorrectedCount} Artikeln '
                              'an die Menge vom Bon angepasst',
                ),
              if (result.quantityUnresolvedCount > 0)
                // Units that cannot be compared are never converted: the stock
                // is unchanged and the user is told to check it.
                _SummaryRow(
                  key: const Key('purchase-success-quantity-unresolved'),
                  icon: Icons.help_outline_rounded,
                  text:
                      result.quantityUnresolvedCount == 1
                          ? 'Bei 1 Artikel passt die Einheit vom Bon nicht zum '
                              'Einkauf – bitte prüfe die Menge im Vorrat'
                          : 'Bei ${result.quantityUnresolvedCount} Artikeln passt '
                              'die Einheit vom Bon nicht zum Einkauf – bitte '
                              'prüfe die Mengen im Vorrat',
                ),
              if (result.shoppingItemsFulfilled > 0)
                _SummaryRow(
                  icon: Icons.checklist_rounded,
                  text: '${result.shoppingItemsFulfilled} Listeneinträge erledigt',
                ),
              if (result.foodExpenseAmount != null)
                _SummaryRow(
                  icon: Icons.euro_rounded,
                  text: '${result.foodExpenseAmount!.toStringAsFixed(2)} € Lebensmittel erfasst',
                ),
              if (result.financeSuppressed)
                // The user's own earlier decision, respected by the backend -
                // said plainly, so a missing amount is not mistaken for a bug.
                const _SummaryRow(
                  key: Key('purchase-success-finance-suppressed'),
                  icon: Icons.money_off_rounded,
                  text:
                      'Nicht in Finanzen gebucht – du hattest diese Ausgabe '
                      'gelöscht',
                ),
              if (result.replayed) ...[
                const SizedBox(height: 12),
                Text(
                  'Dieser Kauf wurde bereits zuvor bestätigt.',
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                ),
              ],
              const SizedBox(height: 32),
              FilledButton(onPressed: onDone, child: const Text('Fertig')),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: AppColors.primaryAccent, size: 22),
          const SizedBox(width: 10),
          // Flexible: a longer line wraps instead of overflowing a phone.
          Flexible(
            child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
          ),
        ],
      ),
    );
  }
}
