import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import 'models/shopping_models.dart';
import 'state/reserve_profiles_controller.dart';
import 'state/shopping_controller.dart';
import 'widgets/reserve_profile_section.dart';

/// SPEC-017C — management-only surface for existing `ReserveProfile`s:
/// works even when NO Shopping row currently exists for a product (the
/// known SPEC-017B UX gap this closes). Creating a NEW profile from an
/// arbitrary product/catalog search is explicitly out of scope — that
/// already happens from `ShoppingItemEditSheet` (SPEC-017B); this screen
/// only lists, edits, and deletes what already exists.
class ReserveProfilesScreen extends ConsumerWidget {
  const ReserveProfilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profiles = ref.watch(reserveProfilesControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Mindestbestände')),
      body: SafeArea(
        child: AsyncView<List<ReserveProfile>>(
          value: profiles,
          onRetry: () =>
              ref.read(reserveProfilesControllerProvider.notifier).refresh(),
          builder: (context, data) {
            if (data.isEmpty) return const _EmptyState();
            return ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: data.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final profile = data[index];
                return _ReserveProfileRow(
                  profile: profile,
                  onEdit: () => _editProfile(context, profile),
                  onDelete: () => _confirmDelete(context, ref, profile),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _editProfile(BuildContext context, ReserveProfile profile) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: _ReserveProfileEditSheet(profile: profile),
      ),
    );
  }

  Future<void> _confirmDelete(
      BuildContext context, WidgetRef ref, ReserveProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mindestbestand entfernen?'),
        content: Text(
          'POLAWARE berücksichtigt für ${profile.displayName} danach keinen '
          'Mindestbestand mehr.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Entfernen'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref
          .read(shoppingControllerProvider.notifier)
          .removeReserveProfileById(profile.id);
      if (!context.mounted) return;
      await ref.read(reserveProfilesControllerProvider.notifier).refresh();
    } catch (e) {
      if (!context.mounted) return;
      final message =
          e is ApiException ? e.message : 'Entfernen fehlgeschlagen.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

class _ReserveProfileRow extends StatelessWidget {
  const _ReserveProfileRow({
    required this.profile,
    required this.onEdit,
    required this.onDelete,
  });

  final ReserveProfile profile;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: ListTile(
        onTap: onEdit,
        title: Text(
          profile.displayName,
          style: theme.textTheme.bodyMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${_trim(profile.reserveAmount)} ${profile.canonicalUnit} Mindestbestand',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'edit') onEdit();
            if (value == 'delete') onDelete();
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'edit', child: Text('Bearbeiten')),
            PopupMenuItem(value: 'delete', child: Text('Entfernen')),
          ],
        ),
      ),
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inventory_2_outlined,
                size: 40, color: AppColors.textMuted),
            const SizedBox(height: 14),
            Text(
              'Noch keine Mindestbestände',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Du kannst einen Mindestbestand direkt bei einem '
              'Einkaufsartikel festlegen.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textMuted),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// The edit bottom sheet's own state — owns the async save/remove
/// lifecycle (saving/removing flags, error surfacing) around the shared,
/// presentation-only [ReserveProfileSection]. Mirrors
/// `_ShoppingItemEditSheetState`'s identical reserve-editing pattern,
/// minus everything unrelated to reserve (no package/amount/price/
/// ownership fields here — this profile may have no Shopping row at all).
class _ReserveProfileEditSheet extends ConsumerStatefulWidget {
  const _ReserveProfileEditSheet({required this.profile});

  final ReserveProfile profile;

  @override
  ConsumerState<_ReserveProfileEditSheet> createState() =>
      _ReserveProfileEditSheetState();
}

class _ReserveProfileEditSheetState
    extends ConsumerState<_ReserveProfileEditSheet> {
  bool _saving = false;
  bool _removing = false;
  String? _error;

  Future<void> _save(double amount) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(shoppingControllerProvider.notifier)
          .setReserveProfileForProduct(
            productKey: widget.profile.productKey,
            dimension: widget.profile.dimension,
            displayName: widget.profile.displayName,
            reserveAmount: amount,
          );
      if (!mounted) return;
      await ref.read(reserveProfilesControllerProvider.notifier).refresh();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Mindestbestand konnte nicht gespeichert werden.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    setState(() {
      _removing = true;
      _error = null;
    });
    try {
      await ref
          .read(shoppingControllerProvider.notifier)
          .removeReserveProfileById(widget.profile.id);
      if (!mounted) return;
      await ref.read(reserveProfilesControllerProvider.notifier).refresh();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Mindestbestand konnte nicht entfernt werden.');
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(widget.profile.displayName, style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            ReserveProfileSection(
              unit: widget.profile.canonicalUnit,
              currentTarget: widget.profile.reserveAmount,
              saving: _saving,
              removing: _removing,
              onSave: _save,
              onRemove: _remove,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style:
                      theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
          ],
        ),
      ),
    );
  }
}
