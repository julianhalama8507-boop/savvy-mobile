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
              Text('Kauf bestätigt', style: theme.textTheme.titleLarge),
              if (result.merchant != null) ...[
                const SizedBox(height: 4),
                Text(result.merchant!, style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted)),
              ],
              const SizedBox(height: 28),
              _SummaryRow(
                icon: Icons.kitchen_rounded,
                text: '${result.inventoryItemsCreated} Artikel in deiner Küche',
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
  const _SummaryRow({required this.icon, required this.text});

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
          Text(text, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    );
  }
}
