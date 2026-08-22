import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/models/auth_models.dart';
import '../data/profile_repository.dart';
import '../models/profile_models.dart';

/// The full, user-global Profile snapshot (SPEC-015A).
///
/// [bodyProfile] / [dietaryProfile] / [nutritionBaseline] are all nullable:
/// a 404 from any of their endpoints is a legitimate "not set yet" answer,
/// not a failure — see [ProfileRepository]'s doc. A genuine network/server
/// failure on any of the four parallel loads instead fails [build] itself
/// (surfacing through the usual `AsyncView` error+retry state), so a real
/// outage is never confused with "nothing set yet".
class ProfileState {
  const ProfileState({
    required this.user,
    required this.bodyProfile,
    required this.dietaryProfile,
    required this.nutritionBaseline,
  });

  final AuthUser user;
  final BodyProfile? bodyProfile;
  final DietaryProfile? dietaryProfile;
  final NutritionBaseline? nutritionBaseline;

  /// Derived, never persisted (CTO decision — no stored stale flag): true
  /// once the body profile has been edited more recently than the
  /// currently confirmed baseline, meaning that confirmed target may no
  /// longer match the user's current body data. Absent/unparsable
  /// timestamps are treated as "not stale" rather than guessed at.
  bool get isBaselineStale {
    final body = bodyProfile;
    final confirmedAt = nutritionBaseline?.confirmedAt;
    if (body == null || confirmedAt == null) return false;
    final bodyUpdatedAt = DateTime.tryParse(body.updatedAt);
    final baselineConfirmedAt = DateTime.tryParse(confirmedAt);
    if (bodyUpdatedAt == null || baselineConfirmedAt == null) return false;
    return bodyUpdatedAt.isAfter(baselineConfirmedAt);
  }

  ProfileState copyWith({
    AuthUser? user,
    BodyProfile? bodyProfile,
    bool clearBodyProfile = false,
    DietaryProfile? dietaryProfile,
    bool clearDietaryProfile = false,
    NutritionBaseline? nutritionBaseline,
    bool clearNutritionBaseline = false,
  }) {
    return ProfileState(
      user: user ?? this.user,
      bodyProfile: clearBodyProfile ? null : (bodyProfile ?? this.bodyProfile),
      dietaryProfile:
          clearDietaryProfile ? null : (dietaryProfile ?? this.dietaryProfile),
      nutritionBaseline: clearNutritionBaseline
          ? null
          : (nutritionBaseline ?? this.nutritionBaseline),
    );
  }
}

/// Owns the Profile screen's data. Deliberately does **not** watch
/// `activeWorkspaceIdProvider` (or any workspace-scoped provider) anywhere
/// in this file — Profile is personal, user-global account configuration,
/// and switching the active workspace must never rebuild or reset it.
class ProfileController extends AutoDisposeAsyncNotifier<ProfileState> {
  @override
  Future<ProfileState> build() async {
    final repo = ref.watch(profileRepositoryProvider);
    final results = await Future.wait([
      repo.getCurrentUser(),
      repo.getBodyProfile(),
      repo.getDietaryProfile(),
      repo.getNutritionBaseline(),
    ]);
    return ProfileState(
      user: results[0] as AuthUser,
      bodyProfile: results[1] as BodyProfile?,
      dietaryProfile: results[2] as DietaryProfile?,
      nutritionBaseline: results[3] as NutritionBaseline?,
    );
  }

  Future<void> refresh() async {
    state = const AsyncLoading<ProfileState>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }
}

final profileControllerProvider =
    AsyncNotifierProvider.autoDispose<ProfileController, ProfileState>(
        ProfileController.new);
