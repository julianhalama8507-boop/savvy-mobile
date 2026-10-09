import 'package:flutter/material.dart';

import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import 'models/northstar_shopping_models.dart';

/// Presentation of a backend shopping urgency, shared by the compact Shopping
/// card and its fullscreen form.
///
/// Needing something today is ordinary planning, not an error: it is never
/// red. TODAY carries the Shopping accent, tomorrow the primary text colour,
/// everything else stays muted. Colour is always paired with
/// [shoppingUrgencyIcon] and a spoken label - never colour alone.
Color shoppingUrgencyColor(NorthstarShoppingUrgency urgency) =>
    switch (urgency) {
      NorthstarShoppingUrgency.today => SavvyWorld.shopping.accent,
      NorthstarShoppingUrgency.tomorrow => AppColors.textPrimary,
      NorthstarShoppingUrgency.later ||
      NorthstarShoppingUrgency.unscheduled => AppColors.textMuted,
    };

/// The semantic status icon of an urgency.
IconData shoppingUrgencyIcon(NorthstarShoppingUrgency urgency) =>
    switch (urgency) {
      NorthstarShoppingUrgency.today => Icons.today_rounded,
      NorthstarShoppingUrgency.tomorrow => Icons.event_rounded,
      NorthstarShoppingUrgency.later => Icons.date_range_rounded,
      NorthstarShoppingUrgency.unscheduled => Icons.remove_rounded,
    };

/// Group heading of an urgency in the fullscreen list.
String shoppingUrgencyLabel(NorthstarShoppingUrgency urgency) =>
    switch (urgency) {
      NorthstarShoppingUrgency.today => 'Heute',
      NorthstarShoppingUrgency.tomorrow => 'Morgen',
      NorthstarShoppingUrgency.later => 'Später',
      NorthstarShoppingUrgency.unscheduled => 'Ohne Termin',
    };

/// What a screen reader says for an urgency icon.
String shoppingUrgencySemantics(NorthstarShoppingUrgency urgency) =>
    switch (urgency) {
      NorthstarShoppingUrgency.today => 'Heute benötigt',
      NorthstarShoppingUrgency.tomorrow => 'Morgen benötigt',
      NorthstarShoppingUrgency.later => 'Später benötigt',
      NorthstarShoppingUrgency.unscheduled => 'Ohne Termin',
    };
