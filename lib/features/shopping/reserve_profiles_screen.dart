import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../auth/state/session_controller.dart';
import 'data/shopping_repository.dart';
import 'models/shopping_models.dart';
import 'state/reserve_profiles_controller.dart';
import 'state/shopping_controller.dart';
import 'widgets/reserve_profile_section.dart';

/// SPEC-017C + POL-57 P0D — the canonical surface for `ReserveProfile`s:
/// works even when NO Shopping row currently exists for a product. Also
/// the ONE place a brand-new profile can be created from arbitrary
/// free-text product search (via `GET /shopping/{ws}/product-lookup`) —
/// the onboarding "Dinge, die nie ausgehen sollen" step links straight to
/// this exact screen (see `ShoppingContinuationScreen`), so that flow gets
/// the real creation UI for free, with no second implementation.
class ReserveProfilesScreen extends ConsumerWidget {
  const ReserveProfilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profiles = ref.watch(reserveProfilesControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mindestbestände'),
        actions: [
          IconButton(
            tooltip: 'Mindestbestand hinzufügen',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _createProfile(context),
          ),
        ],
      ),
      body: SafeArea(
        child: AsyncView<List<ReserveProfile>>(
          value: profiles,
          onRetry: () =>
              ref.read(reserveProfilesControllerProvider.notifier).refresh(),
          builder: (context, data) {
            if (data.isEmpty) {
              return _EmptyState(onCreate: () => _createProfile(context));
            }
            return ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: data.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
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

  Future<void> _createProfile(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: const _CreateReserveProfileSheet(),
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
  const _EmptyState({required this.onCreate});

  final VoidCallback onCreate;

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
              'Was soll nie ausgehen?',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Lege fest, wovon POLAWARE immer einen Mindestbestand für dich '
              'einplant — z. B. Milch oder Toilettenpapier.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Mindestbestand hinzufügen'),
            ),
          ],
        ),
      ),
    );
  }
}

/// POL-57 P0D — the real "search -> select -> amount -> save" creation
/// flow: resolves free text via `GET /shopping/{ws}/product-lookup` (the
/// same canonical (product_key, dimension) identity every other Shopping/
/// Inventory write already uses), then reuses [ReserveProfileSection] —
/// the exact same amount-entry widget `_ReserveProfileEditSheet` uses — so
/// there is only ever one reserve-amount UI in this app.
class _CreateReserveProfileSheet extends ConsumerStatefulWidget {
  const _CreateReserveProfileSheet();

  @override
  ConsumerState<_CreateReserveProfileSheet> createState() =>
      _CreateReserveProfileSheetState();
}

class _CreateReserveProfileSheetState
    extends ConsumerState<_CreateReserveProfileSheet> {
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  bool _saving = false;
  ProductLookup? _resolved;
  String? _error;

  /// Diet-agnostic staples — genuinely safe pre-fills for none/vegetarian/
  /// vegan alike, since this screen has no per-user dietary-restriction
  /// state to read today (that only exists inside the onboarding draft).
  /// Never auto-created: tapping a chip only fills the search box, exactly
  /// like every other search suggestion in this app.
  static const _starterSuggestions = [
    'Milch',
    'Toilettenpapier',
    'Nudeln',
    'Reis',
    'Öl',
  ];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _runSearch([String? query]) async {
    final text = (query ?? _search.text).trim();
    if (text.isEmpty || _searching) return;
    if (query != null) _search.text = query;
    setState(() {
      _searching = true;
      _error = null;
      _resolved = null;
    });
    try {
      final workspaceId = ref.read(activeWorkspaceIdProvider);
      final result =
          await ref.read(shoppingRepositoryProvider).lookupProduct(workspaceId, text);
      if (!mounted) return;
      setState(() => _resolved = result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'Suche fehlgeschlagen.';
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _save(double amount) async {
    final resolved = _resolved;
    if (resolved == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(shoppingControllerProvider.notifier).setReserveProfileForProduct(
            productKey: resolved.productKey,
            dimension: resolved.dimension,
            displayName: resolved.displayName,
            reserveAmount: amount,
          );
      if (!mounted) return;
      await ref.read(reserveProfilesControllerProvider.notifier).refresh();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Mindestbestand konnte nicht gespeichert werden.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final resolved = _resolved;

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
            Text('Was soll nie ausgehen?', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Suche einen Artikel, dann legst du fest, wie viel davon immer '
              'da sein soll.',
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _runSearch(),
              decoration: const InputDecoration(
                hintText: 'z. B. Milch',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final suggestion in _starterSuggestions)
                  ActionChip(
                    label: Text(suggestion),
                    onPressed:
                        _searching ? null : () => _runSearch(suggestion),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _searching ? null : () => _runSearch(),
                child: _searching
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Suchen'),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style:
                      theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
            if (resolved != null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(resolved.icon, style: const TextStyle(fontSize: 20)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(resolved.displayName,
                        style: theme.textTheme.titleSmall),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ReserveProfileSection(
                unit: resolved.canonicalUnit,
                currentTarget: null,
                saving: _saving,
                removing: false,
                onSave: _save,
              ),
            ],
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
