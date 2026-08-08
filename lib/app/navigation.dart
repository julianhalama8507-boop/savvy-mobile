import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The five root tabs of the Savvy shell.
///
/// SPEC-011B Phase 1: `nutrition` was promoted from a Dashboard-only hero
/// section to a real world, inserted between `today` and `kitchen`. Every
/// other tab's *relative* order is unchanged, but every ordinal (`.index`)
/// after `today` shifted by one — see [SavvyWorld.pager] and
/// [SelectedTabNotifier.selectForTileKey] for the call sites that depended
/// on the previous four-value layout.
enum SavvyTab { today, nutrition, kitchen, shopping, finance }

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
  SavvyTab build() => SavvyTab.today;

  void select(SavvyTab tab) => state = tab;

  /// Maps a backend tile key (`budget`, `calories`, `expiry`, `shopping`)
  /// to its domain tab.
  ///
  /// SPEC-011B Phase 1: `calories` now routes to the real Nutrition world
  /// instead of staying on Today — the macro donut still lives on Today too
  /// (both read the same canonical `MacroSummary`), but the status tile's
  /// job is to jump somewhere more specific than "you're already here".
  void selectForTileKey(String key) {
    state = switch (key) {
      'calories' => SavvyTab.nutrition,
      'expiry' => SavvyTab.kitchen,
      'shopping' => SavvyTab.shopping,
      'budget' => SavvyTab.finance,
      _ => SavvyTab.today,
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
