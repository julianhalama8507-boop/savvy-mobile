import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../auth/state/session_controller.dart';

/// A learned preference as the backend derives it from the evidence ledger.
class LearnedPreference {
  const LearnedPreference({
    required this.subjectType,
    required this.subjectKey,
    required this.displayName,
    required this.state,
    required this.explicit,
    required this.score,
    required this.confidence,
    required this.eventCount,
  });

  /// `ingredient` | `recipe`
  final String subjectType;
  final String subjectKey;
  final String displayName;

  /// `liked` | `disliked` | `leaning_liked` | `leaning_disliked`
  final String state;
  final bool explicit;
  final double score;
  final double confidence;
  final int eventCount;

  bool get isPositive => state == 'liked' || state == 'leaning_liked';

  factory LearnedPreference.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('preference must be an object');
    final j = Map<String, dynamic>.from(raw);
    String s(String key) {
      final v = j[key];
      if (v is String && v.isNotEmpty) return v;
      throw FormatException('Missing or invalid "$key"');
    }

    const states = {'liked', 'disliked', 'leaning_liked', 'leaning_disliked'};
    final state = s('state');
    if (!states.contains(state)) throw FormatException('Unknown state: $state');
    final explicit = j['explicit'];
    final score = j['score'];
    final confidence = j['confidence'];
    final count = j['event_count'];
    if (explicit is! bool || score is! num || confidence is! num || count is! int) {
      throw const FormatException('Invalid preference numbers');
    }
    return LearnedPreference(
      subjectType: s('subject_type'),
      subjectKey: s('subject_key'),
      displayName: s('display_name'),
      state: state,
      explicit: explicit,
      score: score.toDouble(),
      confidence: confidence.toDouble(),
      eventCount: count,
    );
  }
}

class LearnedPreferences {
  const LearnedPreferences({
    required this.ingredients,
    required this.recipes,
    required this.note,
  });

  final List<LearnedPreference> ingredients;
  final List<LearnedPreference> recipes;
  final String note;

  bool get isEmpty => ingredients.isEmpty && recipes.isEmpty;

  factory LearnedPreferences.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('preferences must be an object');
    final j = Map<String, dynamic>.from(raw);
    List<LearnedPreference> list(String key) {
      final v = j[key];
      if (v is! List) throw FormatException('Missing "$key"');
      return List.unmodifiable(v.map(LearnedPreference.fromJson));
    }

    final note = j['note'];
    return LearnedPreferences(
      ingredients: list('ingredients'),
      recipes: list('recipes'),
      note: note is String ? note : '',
    );
  }
}

/// The explicit statement a user can make about an ingredient.
enum IngredientStance {
  like('like'),
  dislike('dislike'),
  neutral('neutral');

  const IngredientStance(this.wire);
  final String wire;
}

class PreferencesRepository {
  const PreferencesRepository(this._client);

  final ApiClient _client;

  Future<LearnedPreferences> fetchLearned(String workspaceId) async =>
      LearnedPreferences.fromJson(
        await _client.getObject('/preferences/$workspaceId/learned'),
      );

  /// Appends an explicit correction event; nothing historical is rewritten.
  Future<void> correctIngredient(
    String workspaceId, {
    required String productKey,
    required IngredientStance stance,
  }) async {
    await _client.postObject(
      '/preferences/$workspaceId/ingredients/correct',
      body: {'product_key': productKey, 'state': stance.wire},
    );
  }
}

final preferencesRepositoryProvider = Provider<PreferencesRepository>(
  (ref) => PreferencesRepository(ref.watch(apiClientProvider)),
);

final learnedPreferencesProvider =
    AsyncNotifierProvider.autoDispose<LearnedPreferencesController, LearnedPreferences>(
  LearnedPreferencesController.new,
);

class LearnedPreferencesController
    extends AutoDisposeAsyncNotifier<LearnedPreferences> {
  @override
  Future<LearnedPreferences> build() => ref
      .watch(preferencesRepositoryProvider)
      .fetchLearned(ref.watch(activeWorkspaceIdProvider));

  /// Corrects one ingredient, then re-reads the derived view. A failure is
  /// rethrown for the UI to show; the previous list stays visible.
  Future<void> correct(String productKey, IngredientStance stance) async {
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    await ref.read(preferencesRepositoryProvider).correctIngredient(
          workspaceId,
          productKey: productKey,
          stance: stance,
        );
    state = await AsyncValue.guard(
      () => ref.read(preferencesRepositoryProvider).fetchLearned(workspaceId),
    );
  }
}
