import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The three root worlds of the POLAWARE shell.
///
/// Nutrition and Kitchen are no longer root worlds: they are nested screens
/// opened from the Dashboard (see `nested_navigation.dart`).
enum SavvyTab { dashboard, shopping, finance }

/// Currently selected bottom-navigation tab — the single source of truth for
/// *which world is settled*.
///
/// Status tiles on the Today screen write to this provider to jump straight
/// into the matching domain screen (SPEC-002, Deliverable 4). The root shell
/// mirrors this value onto its `PageView` controller and vice-versa, so the
/// public API here is intentionally unchanged: existing callers
/// (`select`, `selectForTileKey`) keep working exactly as before.
final selectedTabProvider =
    NotifierProvider<SelectedTabNotifier, SavvyTab>(SelectedTabNotifier.new);

class SelectedTabNotifier extends Notifier<SavvyTab> {
  @override
  SavvyTab build() => SavvyTab.dashboard;

  void select(SavvyTab tab) => state = tab;

  /// Maps a backend tile key (`budget`, `calories`, `expiry`, `shopping`)
  /// to its domain tab.
  ///
  /// `calories` and `expiry` live inside the Dashboard world now, so they
  /// resolve to [SavvyTab.dashboard].
  void selectForTileKey(String key) {
    state = switch (key) {
      'shopping' => SavvyTab.shopping,
      'budget' => SavvyTab.finance,
      _ => SavvyTab.dashboard,
    };
  }
}

/// Live, *fractional* horizontal position of the root `PageView`
/// (e.g. `1.37` while the finger is mid-swipe between Kitchen and Shopping).
///
/// [selectedTabProvider] answers "which world settled?"; this provider answers
/// "where between two worlds are we right now?". Only the widgets that must
/// track the finger frame-by-frame — the ambient world glow and the animated
/// navigation bar — watch this, so the per-frame rebuilds stay scoped to two
/// small, repaint-bounded widgets and never reach the page content.
///
/// The root shell feeds this from a listener on its `PageController`; nothing
/// else should write to it.
final worldTransitionProvider =
    NotifierProvider<WorldTransitionNotifier, double>(
        WorldTransitionNotifier.new);

class WorldTransitionNotifier extends Notifier<double> {
  @override
  double build() => ref.read(selectedTabProvider).index.toDouble();

  /// Records the current fractional page offset, clamped to the valid range.
  /// No-ops on sub-pixel deltas to avoid needless rebuilds during a fling.
  void setOffset(double value) {
    final maxOffset = (SavvyTab.values.length - 1).toDouble();
    final clamped = value.clamp(0.0, maxOffset);
    if ((clamped - state).abs() < 0.0005) return;
    state = clamped;
  }
}
