import 'package:flutter/material.dart';

import '../../../core/design/animation_system.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';

class SpringSelectionTile extends StatelessWidget {
  const SpringSelectionTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.emoji,
    this.icon,
  });

  final String label;
  final String? subtitle;
  final String? emoji;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // SPEC-011B Phase 3: PressableScale gives selectors the same "MICRO"
    // tactile press feedback as every other primary interaction in the app
    // (one action = one clear visual response), layered on top of the
    // existing AnimatedContainer selected/unselected color morph.
    return PressableScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          color: selected
              ? AppColors.primaryAccent.withValues(alpha: 0.14)
              : AppColors.surface,
          border: Border.all(
            color: selected ? AppColors.primaryAccent : AppColors.border,
            width: 1.5,
          ),
        ),
        child: Row(
          children: [
            if (emoji != null) ...[
              Text(emoji!, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 12),
            ] else if (icon != null) ...[
              Icon(
                icon,
                size: 20,
                color: selected ? AppColors.primaryAccent : AppColors.textMuted,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted),
                    ),
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              color: selected ? AppColors.primaryAccent : AppColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}