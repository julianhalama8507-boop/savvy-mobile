import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../app/nested_navigation.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../recipes/models/protein_resolution.dart';
import '../../recipes/recipes_screen.dart';
import '../models/today_models.dart';
import '../state/today_controller.dart';
import 'dismiss_reason_sheet.dart';
import 'snooze_window_sheet.dart';

/// SPEC-016A — The Today hero: exactly ONE deterministic, explainable,
/// cross-domain Next Best Action, or a calm empty state.
///
/// Deliberately not "a meal recommendation" — it replaces the old,
/// recipe-only `ExpandableMealCard` in this hero position because a single
/// widget conditioned on several structurally different candidate types
/// (expiry / shopping shortfall / nutrition gap / SPEC-016B's
/// planned-meal) would become exactly the "conditional monster" the
/// approved SPEC-016 plan warns against; this widget stays focused on one
/// job: show the Top-1 fact and route to the right world on tap. No
/// ranking, no scoring, no reroll — the backend already picked the single
/// best candidate (or none); this widget never second-guesses that.
///
/// SPEC-020A: the card body/header tap still only ever navigates (never
/// mutates/records intent) — that rule from SPEC-016B stays exactly as it
/// was.
///
/// SPEC-025A adds the Action Lifecycle around this same hero, without
/// changing that navigation-only rule for the passive tap:
///  * `shown` is recorded once per exposure as soon as a real action
///    renders (see [_recordShownOnce]) — never from a backend GET/prefetch.
///  * The one explicit, labelled primary button ("Öffnen" / "Als gegessen
///    markieren") is the ONLY place `accepted` is recorded — an explicit,
///    deliberate choice, distinct from the passive whole-card tap. For
///    `planned_meal` specifically it also triggers the real canonical Meal
///    Completion via `TodayController.accept`, which reports `completed`
///    only on genuine backend success — never fabricated here.
///  * "Warum?" renders only the backend's own structured `reason_facts` —
///    this widget never derives or guesses an explanation of its own.
///  * Dismiss/snooze suppress this exact recommendation (by its stable
///    backend-issued identity) without ever locally hiding/replacing the
///    card itself — the next `refresh()` shows whatever the backend
///    honestly ranks next.
class NextBestActionCard extends ConsumerStatefulWidget {
  const NextBestActionCard({
    super.key,
    required this.action,
    required this.dayState,
    this.alternatives = const [],
  });

  final NextBestAction? action;

  /// SPEC-025B: at most two runner-ups from the SAME backend ranking pass
  /// as [action] — drives the subtle "Andere Idee" affordance below. Never
  /// rendered as its own list/carousel; only ever consumed one at a time,
  /// in the SERVER-decided order, via [TodayController.replacePrimaryWithAlternative].
  final List<NextBestAction> alternatives;

  /// `null` action is NOT the same fact as `dayState == 'DAY_COMPLETE'` —
  /// kept as a separate input so the empty state can tell them apart
  /// instead of implying the day is over just because nothing is urgent.
  final String dayState;

  @override
  ConsumerState<NextBestActionCard> createState() =>
      _NextBestActionCardState();
}

class _NextBestActionCardState extends ConsumerState<NextBestActionCard> {
  /// Local, UX-only single-flight guard for the explicit primary CTA —
  /// blocks a second tap while a request from THIS card is already in
  /// flight. Not the correctness authority: the backend's own idempotent
  /// replay (keyed by `exposure_id`/plan status) remains the real safety
  /// net; this boolean only prevents an avoidable duplicate request.
  bool _isAccepting = false;
  bool _explainExpanded = false;
  /// SPEC-025B: local, UX-only single-flight guard for "Andere Idee" —
  /// same role as [_isAccepting], never a correctness authority.
  bool _isReplacing = false;

  @override
  void initState() {
    super.initState();
    _recordShownOnce();
  }

  @override
  void didUpdateWidget(covariant NextBestActionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.action?.recommendationFingerprint !=
        oldWidget.action?.recommendationFingerprint) {
      setState(() => _explainExpanded = false);
    }
    // Always safe to call: `TodayController.recordShownOnce` caches by
    // `recommendationFingerprint` itself (see that class's docstring), so
    // a rebuild with the SAME fingerprint is a cache hit here — never a
    // network request — while a genuinely new/resurfaced fingerprint
    // correctly triggers a fresh `shown` submission.
    _recordShownOnce();
  }

  /// SPEC-025A: fires exactly once per real exposure — the card is only
  /// ever built when the backend already decided to show this action (no
  /// separate "is it visible on screen" check exists in this simple,
  /// single-hero layout: rendering the Today screen with a real,
  /// non-null action IS the presentation event). Deduplicated by
  /// `recommendationFingerprint` inside `TodayController` itself (which
  /// mints/caches the actual `exposure_id` server-side), so a rebuild/
  /// retry from this widget is always safe and never doubles up.
  void _recordShownOnce() {
    final current = widget.action;
    if (current == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(todayControllerProvider.notifier).recordShownOnce(current);
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.action;
    if (current == null) {
      return _EmptyStateCard(dayComplete: widget.dayState == 'DAY_COMPLETE');
    }

    // SPEC-025B: a plain crossfade when the replacement swaps the visible
    // primary — keyed by `recommendationFingerprint` (the same identity
    // `didUpdateWidget` above already resets `_explainExpanded` on), never
    // pretending the swap itself is an accept/completion.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: KeyedSubtree(
        key: ValueKey(current.recommendationFingerprint),
        child: _buildCard(context, current),
      ),
    );
  }

  Widget _buildCard(BuildContext context, NextBestAction current) {
    final world = _worldFor(current.action.destination);
    final theme = Theme.of(context);
    final explanations = _explanationsFor(current);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            world.accent.withValues(alpha: 0.16),
            AppColors.surface,
          ],
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          // SPEC-020A: unchanged — the whole-card/header tap is ALWAYS
          // navigation-only, for every type including `planned_meal`. It
          // must never mutate or record `accepted`; only the explicit CTA
          // below may.
          onTap: () => _open(context, current),
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: world.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(_iconFor(current.type),
                          size: 18, color: world.accent),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _labelFor(current.type),
                        style: theme.textTheme.labelMedium
                            ?.copyWith(color: world.accent),
                      ),
                    ),
                    _IconOnlyButton(
                      icon: Icons.snooze_rounded,
                      tooltip: 'Später erinnern',
                      onPressed: () => _snooze(current),
                    ),
                    _IconOnlyButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Verwerfen',
                      onPressed: () => _dismiss(current),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  current.title,
                  style:
                      theme.textTheme.headlineMedium?.copyWith(fontSize: 22),
                ),
                if (current.reason.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    current.reason,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                ],
                if (explanations.isNotEmpty || widget.alternatives.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (explanations.isNotEmpty)
                        InkWell(
                          onTap: () => setState(
                              () => _explainExpanded = !_explainExpanded),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Warum diese Empfehlung?',
                                  style: theme.textTheme.labelSmall
                                      ?.copyWith(color: world.accent),
                                ),
                                Icon(
                                  _explainExpanded
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  size: 16,
                                  color: world.accent,
                                ),
                              ],
                            ),
                          ),
                        ),
                      // SPEC-025B: "Andere Idee" — only when the backend
                      // actually returned a runner-up alongside this
                      // primary; consumes the FIRST alternative in the
                      // server-decided order, never a client reordering.
                      if (widget.alternatives.isNotEmpty) ...[
                        if (explanations.isNotEmpty) const SizedBox(width: 14),
                        InkWell(
                          onTap: _isReplacing ? null : () => _replace(current),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              'Andere Idee',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: AppColors.textMuted,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_explainExpanded)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ...explanations.map(
                            (fact) => Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: Text(
                                '• $fact',
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: AppColors.textMuted),
                              ),
                            ),
                          ),
                          // SPEC-025C: PERSONAL explanation — visually
                          // distinct (italic, muted) from the SITUATION
                          // facts above, and only ever rendered from the
                          // backend's own structured, evidence-backed
                          // `personal_fit_reasons` — never derived here.
                          ..._personalFitLinesFor(current).map(
                            (line) => Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: Text(
                                '• $line',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: AppColors.textMuted,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (_previewLineFor(current) != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    _previewLineFor(current)!,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                ],
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: current.type == NextBestActionType.plannedMeal
                      ? _buildPrimaryButton(
                          world, 'Als gegessen markieren', current)
                      : OutlinedButton(
                          onPressed:
                              _isAccepting ? null : () => _accept(current),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: world.accent,
                            side: BorderSide(
                                color: world.accent.withValues(alpha: 0.5)),
                          ),
                          child: Text(_ctaLabelFor(current)),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// SPEC-025A: renders ONLY the backend's own structured `reason_facts` —
  /// every string here is composed from already-canonical, already-typed
  /// facts (counts, names, ids) the server computed; nothing is guessed or
  /// derived client-side, and a fact this client build doesn't recognize
  /// is simply omitted rather than shown as a raw/garbled value.
  static List<String> _explanationsFor(NextBestAction action) {
    final facts = action.reasonFacts;
    final lines = <String>[];
    if (facts.itemNames != null && facts.itemNames!.isNotEmpty) {
      lines.add('Betrifft: ${facts.itemNames!.join(", ")}');
    }
    if (facts.nearestDaysUntilExpiry != null) {
      final days = facts.nearestDaysUntilExpiry!;
      lines.add(
        days < 0
            ? 'Bereits abgelaufen'
            : days == 0
                ? 'Läuft heute ab'
                : 'Läuft in $days Tag(en) ab',
      );
    }
    if (facts.recipeName != null) {
      lines.add('Rezept: ${facts.recipeName}');
    }
    if (facts.recipeNames != null && facts.recipeNames!.isNotEmpty) {
      lines.add('Für: ${facts.recipeNames!.join(", ")}');
    }
    if (facts.expiringItemNames != null &&
        facts.expiringItemNames!.isNotEmpty) {
      lines.add(
          'Nutzt ablaufende Zutaten: ${facts.expiringItemNames!.join(", ")}');
    }
    if (facts.remainingProteinG != null) {
      lines.add(
          '${facts.remainingProteinG!.toStringAsFixed(0)} g Protein bis zum Tagesziel');
    }
    if (facts.count != null && lines.isEmpty) {
      lines.add('${facts.count} betroffen');
    }
    return lines;
  }

  /// The explicit, intentional primary CTA. Truthfully labelled — for
  /// `planned_meal` the canonical backend mutation marks the meal done,
  /// deducts Inventory (FEFO, servings-scaled), and logs the meal's
  /// calories, so the copy says exactly that, never wording like
  /// "cook"/"prepare" that would describe only part of what actually
  /// happens.
  ///
  /// Plan-id safety: a `planned_meal` candidate without a real,
  /// backend-provided `plan_id` is malformed/unexpected data — never
  /// invented, searched for by recipe/title, or inferred client-side. The
  /// button stays visible (so the card remains renderable) but disabled,
  /// so it can never fire a mutation with a missing/fabricated id.
  Widget _buildPrimaryButton(
      SavvyWorld world, String label, NextBestAction current) {
    final planId = current.action.planId;
    if (planId == null || planId.isEmpty) {
      return FilledButton(onPressed: null, child: Text(label));
    }

    return FilledButton(
      onPressed: _isAccepting ? null : () => _accept(current),
      style: FilledButton.styleFrom(
        backgroundColor: world.accent,
        foregroundColor: Colors.white,
      ),
      child: _isAccepting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Text(label),
    );
  }

  /// SPEC-025A: the ONE explicit-CTA execution path. Always records
  /// `accepted` first via `TodayController.accept`. For `planned_meal`
  /// with a real `plan_id`, that same call also invokes the canonical Meal
  /// Completion command server-side and reports `completed` only on real
  /// success — this method never fabricates a "done" message for a type
  /// that never actually completed anything (see `TodayActionAcceptResult`'s
  /// docstring). Every other type stays navigation-only: after `accepted`
  /// is recorded, this still navigates exactly like the old `_open` path
  /// did, so existing navigation behavior is unchanged.
  Future<void> _accept(NextBestAction current) async {
    if (_isAccepting) return;
    setState(() => _isAccepting = true);
    try {
      final result =
          await ref.read(todayControllerProvider.notifier).accept(current);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      if (result.completed) {
        _showCompletionFeedback(current, result.loggedKcal ?? 0);
      } else if (current.type != NextBestActionType.plannedMeal) {
        _open(context, current);
      }
    } catch (e) {
      if (!mounted) return;
      final message =
          e is ApiException ? e.message : 'Aktion fehlgeschlagen.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(message),
            backgroundColor: AppColors.surfaceElevated),
      );
    } finally {
      if (mounted) setState(() => _isAccepting = false);
    }
  }

  /// Post-completion feedback — thumbs up/down, DATA COLLECTION ONLY in
  /// SPEC-025A (never influences ranking; see `TodayController.sendFeedback`).
  /// Shown only here, where completion semantics genuinely make sense (a
  /// real canonical action just succeeded) — never for a navigation-only
  /// accept, which completed nothing to give feedback on.
  void _showCompletionFeedback(NextBestAction current, double loggedKcal) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: Row(
          children: [
            Expanded(
              child: Text(
                'Guten Appetit! ${loggedKcal.toStringAsFixed(0)} kcal geloggt.',
              ),
            ),
            IconButton(
              icon: const Icon(Icons.thumb_up_outlined, size: 18),
              tooltip: 'Gute Empfehlung',
              onPressed: () {
                ref
                    .read(todayControllerProvider.notifier)
                    .sendFeedback(current, positive: true);
                messenger.hideCurrentSnackBar();
              },
            ),
            IconButton(
              icon: const Icon(Icons.thumb_down_outlined, size: 18),
              tooltip: 'Nicht hilfreich',
              onPressed: () {
                ref
                    .read(todayControllerProvider.notifier)
                    .sendFeedback(current, positive: false);
                messenger.hideCurrentSnackBar();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _dismiss(NextBestAction current) async {
    final reason = await DismissReasonSheet.show(context);
    if (reason == null || !mounted) return;
    HapticFeedback.selectionClick();
    try {
      await ref
          .read(todayControllerProvider.notifier)
          .dismiss(current, reason);
    } catch (e) {
      if (!mounted) return;
      final message =
          e is ApiException ? e.message : 'Verwerfen fehlgeschlagen.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _snooze(NextBestAction current) async {
    final window = await SnoozeWindowSheet.show(context);
    if (window == null || !mounted) return;
    HapticFeedback.selectionClick();
    try {
      await ref
          .read(todayControllerProvider.notifier)
          .snooze(current, window);
    } catch (e) {
      if (!mounted) return;
      final message =
          e is ApiException ? e.message : 'Erinnerung fehlgeschlagen.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// SPEC-025B: "Andere Idee" — records `replaced` for [current]'s
  /// exposure and swaps to the FIRST backend-ranked alternative. The UI
  /// must never imply this was an accept/completion (see
  /// `TodayController.replacePrimaryWithAlternative`'s docstring) — no
  /// success snackbar, no haptic celebration, just the plain crossfade
  /// already wired via [AnimatedSwitcher] above.
  Future<void> _replace(NextBestAction current) async {
    if (_isReplacing || widget.alternatives.isEmpty) return;
    final alternative = widget.alternatives.first;
    setState(() => _isReplacing = true);
    HapticFeedback.selectionClick();
    try {
      await ref
          .read(todayControllerProvider.notifier)
          .replacePrimaryWithAlternative(current, alternative);
    } catch (e) {
      if (!mounted) return;
      final message =
          e is ApiException ? e.message : 'Andere Idee nicht verfügbar.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _isReplacing = false);
    }
  }

  /// SPEC-025C: closed-vocabulary PERSONAL lines — one fixed, translated
  /// label per backend reason code. An unrecognized code (a future
  /// backend addition this build doesn't know yet) is simply omitted,
  /// same forward-compatibility rule as [_explanationsFor].
  static List<String> _personalFitLinesFor(NextBestAction action) {
    return action.personalFitReasons
        .map((reason) => switch (reason.code) {
              'recent_positive_feedback' => 'Dir hat das zuletzt gefallen.',
              'recent_negative_feedback' => 'Das hat dir zuletzt nicht gefallen.',
              'recently_completed_same_target' => 'Das hast du zuletzt erledigt.',
              'recently_accepted_same_target' => 'Das hast du zuletzt gewählt.',
              'repeated_dont_want_this' => 'Das wolltest du zuletzt öfter nicht.',
              _ => null,
            })
        .whereType<String>()
        .toList(growable: false);
  }

  /// SPEC-025C: truthful consequence preview — ONLY ever built from a
  /// non-null backend value; a `null` `previewKcal`/`previewProteinG`
  /// (no canonical nutrition data exists for this candidate) renders
  /// nothing at all, never a fabricated "0 kcal".
  static String? _previewLineFor(NextBestAction action) {
    final kcal = action.reasonFacts.previewKcal;
    final protein = action.reasonFacts.previewProteinG;
    if (kcal == null && protein == null) return null;
    final parts = <String>[
      if (kcal != null) '${kcal.toStringAsFixed(0)} kcal',
      if (protein != null) '${protein.toStringAsFixed(0)} g Protein',
    ];
    return parts.join(' · ');
  }

  void _open(BuildContext context, NextBestAction current) {
    HapticFeedback.selectionClick();
    // SPEC-016C: `recipes` has no bottom-nav tab to switch to — the Recipes
    // screen is only reachable by pushing it directly (see
    // `recipes_screen.dart`; `RecipesScreen` is not a `SavvyTab`). Pure
    // navigation only, never a mutation and never an `accepted` write —
    // see `_accept` above for the one, separate, explicit path that
    // records intent and may mutate.
    if (current.action.destination == NextBestActionDestination.recipes) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              RecipesScreen(highlightRecipeId: current.action.recipeId),
        ),
      );
      return;
    }
    // POL-57: a protein gap no longer ends at a generic Nutrition screen —
    // it opens Recipes in protein-resolution mode, carrying the backend's
    // own `remaining_protein_g` fact. Without that structured fact there is
    // nothing truthful to resolve, so the original Nutrition routing stays.
    final proteinGap = _proteinGapFor(current);
    if (proteinGap != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RecipesScreen(proteinGap: proteinGap),
        ),
      );
      return;
    }
    // Kitchen and Nutrition are nested Dashboard screens (pushed routes);
    // Shopping and the Dashboard itself are root worlds (tab selection).
    switch (current.action.destination) {
      case NextBestActionDestination.kitchen:
        openKitchenScreen<void>(context);
      case NextBestActionDestination.nutrition:
        openNutritionScreen<void>(context);
      case NextBestActionDestination.shopping:
        ref.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
      case NextBestActionDestination.today:
        ref.read(selectedTabProvider.notifier).select(SavvyTab.dashboard);
      case NextBestActionDestination.recipes:
        break; // handled above
    }
  }

  /// The explicit CTA text. A protein gap invites finding a concrete meal;
  /// every other candidate keeps the neutral "Öffnen".
  String _ctaLabelFor(NextBestAction action) =>
      _hasProteinGapFact(action) ? 'Passendes Meal finden' : 'Öffnen';

  static bool _hasProteinGapFact(NextBestAction action) =>
      action.type == NextBestActionType.nutritionGap &&
      action.reasonFacts.remainingProteinG != null;

  /// Builds the protein-resolution context from what Today already knows —
  /// the backend's structured gap, its canonical remaining kcal and today's
  /// plan, plus whether "Kein Kochen" / "Unterwegs" is active (from both the
  /// viewer's toggles and the decision's own `context_effects`).
  ProteinGapContext? _proteinGapFor(NextBestAction action) {
    if (!_hasProteinGapFact(action)) return null;
    final today = ref.read(todayControllerProvider).valueOrNull;
    final active = ref.read(todayControllerProvider.notifier).activeContext;
    final cookingBlocked = active.contains(TodayContext.noCooking) ||
        active.contains(TodayContext.away) ||
        action.contextEffects.contains('no_cooking_active') ||
        action.contextEffects.contains('away_active');
    final macros = today?.macros;
    return ProteinGapContext(
      remainingProteinG: action.reasonFacts.remainingProteinG!,
      remainingKcal:
          (macros != null && macros.goal > 0) ? macros.remaining : null,
      plannedToday: today?.plan ?? const [],
      cookingBlocked: cookingBlocked,
    );
  }

  /// Accent identity per destination. Nested screens keep their own world
  /// colour even though they are no longer root worlds.
  static SavvyWorld _worldFor(NextBestActionDestination destination) =>
      switch (destination) {
        NextBestActionDestination.kitchen => SavvyWorld.kitchen,
        NextBestActionDestination.shopping => SavvyWorld.shopping,
        NextBestActionDestination.nutrition => SavvyWorld.nutrition,
        NextBestActionDestination.today => SavvyWorld.dashboard,
        NextBestActionDestination.recipes => SavvyWorld.kitchen,
      };

  static IconData _iconFor(NextBestActionType type) => switch (type) {
        NextBestActionType.expiry => Icons.radar_rounded,
        NextBestActionType.shoppingShortfall => Icons.shopping_cart_rounded,
        NextBestActionType.nutritionGap => Icons.bolt_rounded,
        NextBestActionType.plannedMeal => Icons.soup_kitchen_rounded,
        NextBestActionType.recipeSuggestion => Icons.restaurant_menu_rounded,
      };

  static String _labelFor(NextBestActionType type) => switch (type) {
        NextBestActionType.expiry => 'LÄUFT AB',
        NextBestActionType.shoppingShortfall => 'FEHLT FÜR HEUTE',
        NextBestActionType.nutritionGap => 'NÄHRWERT',
        NextBestActionType.plannedMeal => 'BEREIT ZUM KOCHEN',
        NextBestActionType.recipeSuggestion => 'REZEPT-IDEE',
      };
}

/// Small, tappable, tooltip-carrying icon button for the card header's
/// dismiss/snooze affordances — stops the enclosing `InkWell`'s
/// navigation-only tap from also firing when either is pressed.
class _IconOnlyButton extends StatelessWidget {
  const _IconOnlyButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 18, color: AppColors.textMuted),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
    );
  }
}

/// Shown when there is no strong Next Best Action. Deliberately distinct
/// from "day complete" — most days have long empty-action stretches that
/// are simply fine, not finished.
class _EmptyStateCard extends StatelessWidget {
  const _EmptyStateCard({required this.dayComplete});

  final bool dayComplete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              dayComplete ? Icons.emoji_events_rounded : Icons.check_circle_outline_rounded,
              color: AppColors.success,
              size: 36,
            ),
            const SizedBox(height: 12),
            Text(
              dayComplete ? 'Tag abgeschlossen! 🎉' : 'Alles Wichtige ist im Blick.',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              dayComplete
                  ? 'Alle Mahlzeiten für heute sind erledigt.'
                  : 'Aktuell gibt es keine dringende Aufgabe.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
