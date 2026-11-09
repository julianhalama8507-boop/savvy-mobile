import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/settings/settings_screen.dart';
import 'nested_navigation.dart';

/// Overridable clock seam for the header date (tests pin the day).
final rootClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

const List<String> _weekdays = [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
];

/// German one-line header date, e.g. `Montag 5.10.2026`.
String formatHeaderDate(DateTime date) =>
    '${_weekdays[date.weekday - 1]} ${date.day}.${date.month}.${date.year}';

/// The ONE persistent header of the root screen: POLAWARE (white), the date on
/// a single line beneath it, and the global Settings gear in the upper right and the Inventory (fridge)
/// shortcut in the upper left.
/// It stays put while the World Card beneath it changes.
class GlobalHeader extends ConsumerStatefulWidget {
  const GlobalHeader({super.key});

  @override
  ConsumerState<GlobalHeader> createState() => _GlobalHeaderState();
}

class _GlobalHeaderState extends ConsumerState<GlobalHeader>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The app may have been backgrounded across midnight: re-read the clock.
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = ref.read(rootClockProvider)();
    // The header has a fixed role in the layout: cap text scaling so large
    // accessibility sizes shrink the date instead of wrapping it.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 56),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'POLAWARE',
                    key: const Key('global-header-title'),
                    maxLines: 1,
                    textScaler: scaler,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontSize: 26,
                      color: Colors.white,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      formatHeaderDate(now),
                      key: const Key('global-header-date'),
                      maxLines: 1,
                      softWrap: false,
                      textScaler: scaler,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white70,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            // Same existing route as Settings > "Vorrat prüfen & korrigieren";
            // no fourth world, only a permanent way in (B4-11).
            child: IconButton(
              key: const Key('global-inventory-button'),
              tooltip: 'Vorrat',
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              icon: const Icon(Icons.kitchen_rounded, color: Colors.white),
              onPressed: () => openKitchenScreen<void>(context),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            child: IconButton(
              key: const Key('global-settings-button'),
              tooltip: 'Einstellungen',
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              icon: const Icon(Icons.settings_rounded, color: Colors.white),
              onPressed:
                  () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      settings: const RouteSettings(name: 'settings'),
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
