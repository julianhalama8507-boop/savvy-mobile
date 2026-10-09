import 'package:flutter/material.dart';

import '../../../../core/observability/analytics.dart';
import '../../../../core/observability/analytics_events.dart';
import 'meal_surface_card.dart';

/// FOOD ("DEIN ESSEN"): the first World Card of the root pager.
///
/// It is just the Meal Surface in its compact, viewport-filling form — the
/// dashboard cards that used to surround it (Next Best Action, macros, weekly
/// planner, expiry/shopping tiles, budget chart) are no longer part of the
/// root experience. All state stays in `northstarMealControllerProvider`.
class FoodWorldCard extends StatefulWidget {
  const FoodWorldCard({super.key});

  @override
  State<FoodWorldCard> createState() => _FoodWorldCardState();
}

class _FoodWorldCardState extends State<FoodWorldCard> {
  @override
  void initState() {
    super.initState();
    // Once per mount (the pager keeps this card alive), as the old Today
    // screen did: this is the Today surface of the app.
    analytics.capture(const TodayOpened());
  }

  @override
  Widget build(BuildContext context) => const MealSurfaceCard(fillHeight: true);
}
