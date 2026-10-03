import 'package:flutter/material.dart';

import '../core/design/world_palette.dart';
import '../core/theme/app_colors.dart';
import '../features/calories/calories_screen.dart';
import '../features/kitchen/kitchen_screen.dart';

/// Nutrition and Kitchen are nested screens of the Dashboard world, not root
/// worlds. They are pushed as ordinary routes (with a back button) and keep
/// their own identity colour through [NestedWorldBackdrop].
Future<T?> openNutritionScreen<T>(BuildContext context) => Navigator.of(
  context,
).push<T>(
  _nestedRoute<T>(const CaloriesScreen(), SavvyWorld.nutrition, 'nutrition'),
);

Future<T?> openKitchenScreen<T>(BuildContext context) =>
    Navigator.of(context).push<T>(
      _nestedRoute<T>(const KitchenScreen(), SavvyWorld.kitchen, 'kitchen'),
    );

/// Replaces the current route with the Nutrition screen (used after a recipe
/// is logged from the recipe route, so Back returns to the Dashboard).
Future<T?> replaceWithNutritionScreen<T extends Object?, R extends Object?>(
  BuildContext context,
) => Navigator.of(context).pushReplacement<T, R>(
  _nestedRoute<T>(const CaloriesScreen(), SavvyWorld.nutrition, 'nutrition'),
);

MaterialPageRoute<T> _nestedRoute<T>(
  Widget screen,
  SavvyWorld world,
  String name,
) => MaterialPageRoute<T>(
  settings: RouteSettings(name: 'nested/$name'),
  builder: (_) => NestedWorldBackdrop(world: world, child: screen),
);

/// World-coloured backdrop behind a nested screen whose Scaffold is
/// transparent (it normally sits on the root shell's background).
class NestedWorldBackdrop extends StatelessWidget {
  const NestedWorldBackdrop({
    super.key,
    required this.world,
    required this.child,
  });

  final SavvyWorld world;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.background,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: world.backgroundGradient),
        child: child,
      ),
    );
  }
}
