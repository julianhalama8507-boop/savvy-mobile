import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/features/auth/data/auth_repository.dart';
import 'package:savvy/features/profile/data/profile_repository.dart';
import 'package:savvy/features/profile/models/profile_models.dart';

/// POL-57 — repository/wire-format proof for
/// `GET`/`PATCH /users/me/experience-profile`. Every other repository test
/// in this codebase proves call-site correctness through a fake
/// *repository* (never a fake HTTP layer) — that pattern can't prove what
/// actually gets serialized onto the wire, which is exactly the fact this
/// file needs to prove (partial PATCH omits untouched fields; an explicit
/// `false` survives). [_RecordingAdapter] is a minimal, self-contained
/// [HttpClientAdapter] — no new test dependency, `dio` already ships the
/// interface this implements.
class _RecordingAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;
  Map<String, dynamic>? lastBody;
  Map<String, dynamic> nextResponseBody = const {};
  int nextStatusCode = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      final text = utf8.decode(bytes);
      lastBody =
          text.isEmpty ? const {} : jsonDecode(text) as Map<String, dynamic>;
    } else {
      lastBody = null;
    }

    if (nextStatusCode >= 400) {
      throw DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: nextStatusCode,
          data: nextResponseBody,
        ),
        type: DioExceptionType.badResponse,
      );
    }

    return ResponseBody.fromString(
      jsonEncode(nextResponseBody),
      nextStatusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

({ApiClient client, _RecordingAdapter adapter}) _makeClient() {
  final adapter = _RecordingAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final client = ApiClient(dio: dio, getAccessToken: () => 'fake-token');
  return (client: client, adapter: adapter);
}

void main() {
  group(
    'CharacterVariant / PrimaryGoal enum wire values match the backend exactly',
    () {
      test('CharacterVariant apiValues', () {
        expect(CharacterVariant.neutral.apiValue, 'neutral');
        expect(CharacterVariant.poldi.apiValue, 'poldi');
        expect(CharacterVariant.polina.apiValue, 'polina');
        expect(CharacterVariant.diverse.apiValue, 'diverse');
        expect(CharacterVariant.values, hasLength(4));
      });

      test('PrimaryGoal apiValues', () {
        expect(PrimaryGoal.reduceMentalLoad.apiValue, 'reduce_mental_load');
        expect(PrimaryGoal.eatBetter.apiValue, 'eat_better');
        expect(PrimaryGoal.shopSmarter.apiValue, 'shop_smarter');
        expect(PrimaryGoal.reduceWaste.apiValue, 'reduce_waste');
        expect(PrimaryGoal.values, hasLength(4));
      });

      test(
        'CharacterVariant.fromApi round-trips every value and rejects unknowns',
        () {
          for (final variant in CharacterVariant.values) {
            expect(CharacterVariant.fromApi(variant.apiValue), variant);
          }
          expect(CharacterVariant.fromApi('grizzly-bear'), isNull);
          expect(CharacterVariant.fromApi(null), isNull);
        },
      );

      test(
        'PrimaryGoal.fromApi round-trips every value and rejects unknowns',
        () {
          for (final goal in PrimaryGoal.values) {
            expect(PrimaryGoal.fromApi(goal.apiValue), goal);
          }
          expect(PrimaryGoal.fromApi('get_rich_quick'), isNull);
          expect(PrimaryGoal.fromApi(null), isNull);
        },
      );
    },
  );

  group('DietaryPreference — supported values match the backend exactly', () {
    test('exactly none / vegetarian / vegan, no unsupported diets', () {
      expect(DietaryPreference.values.map((d) => d.apiValue).toSet(), {
        'none',
        'vegetarian',
        'vegan',
      });
    });
  });

  group('ProfileRepository.getExperienceProfile', () {
    test(
      'a 404 is treated as "not created yet" — returns null, not a throw',
      () async {
        final built = _makeClient();
        built.adapter.nextStatusCode = 404;
        final repo = ProfileRepository(
          built.client,
          AuthRepository(built.client),
        );

        final result = await repo.getExperienceProfile();

        expect(result, isNull);
      },
    );

    test('any other failure still propagates', () async {
      final built = _makeClient();
      built.adapter.nextStatusCode = 500;
      final repo = ProfileRepository(
        built.client,
        AuthRepository(built.client),
      );

      expect(repo.getExperienceProfile(), throwsA(anything));
    });

    test('a 200 deserializes every field', () async {
      final built = _makeClient();
      built.adapter.nextResponseBody = {
        'character_variant': 'polina',
        'primary_goal': 'shop_smarter',
        'nutrition_personalization_enabled': true,
        'updated_at': '2026-09-27T00:00:00+00:00',
      };
      final repo = ProfileRepository(
        built.client,
        AuthRepository(built.client),
      );

      final result = await repo.getExperienceProfile();

      expect(result!.characterVariant, CharacterVariant.polina);
      expect(result.primaryGoal, PrimaryGoal.shopSmarter);
      expect(result.nutritionPersonalizationEnabled, isTrue);
    });
  });

  group(
    'ProfileRepository.patchExperienceProfile — partial-update wire format',
    () {
      test(
        'supplying only characterVariant sends only that one field',
        () async {
          final built = _makeClient();
          built.adapter.nextResponseBody = {
            'character_variant': 'poldi',
            'primary_goal': null,
            'nutrition_personalization_enabled': null,
            'updated_at': '2026-09-27T00:00:00+00:00',
          };
          final repo = ProfileRepository(
            built.client,
            AuthRepository(built.client),
          );

          await repo.patchExperienceProfile(
            characterVariant: CharacterVariant.poldi,
          );

          expect(built.adapter.lastOptions!.method, 'PATCH');
          expect(
            built.adapter.lastOptions!.path,
            '/users/me/experience-profile',
          );
          expect(built.adapter.lastBody, {'character_variant': 'poldi'});
        },
      );

      test(
        'explicit nutritionPersonalizationEnabled=false is sent, not omitted',
        () async {
          final built = _makeClient();
          built.adapter.nextResponseBody = {
            'character_variant': null,
            'primary_goal': null,
            'nutrition_personalization_enabled': false,
            'updated_at': '2026-09-27T00:00:00+00:00',
          };
          final repo = ProfileRepository(
            built.client,
            AuthRepository(built.client),
          );

          await repo.patchExperienceProfile(
            nutritionPersonalizationEnabled: false,
          );

          expect(
            built.adapter.lastBody,
            {'nutrition_personalization_enabled': false},
            reason:
                'an explicit `false` must survive serialization exactly like `true` would — '
                'Dart\'s `!= null` check (not a truthiness check) is what makes this work',
          );
          final result = await repo.getExperienceProfile();
          // (second call reuses the same canned response — just confirms the
          // false value deserializes back out correctly too)
          expect(result!.nutritionPersonalizationEnabled, isFalse);
        },
      );

      test(
        'supplying all three fields sends exactly those three, nothing else',
        () async {
          final built = _makeClient();
          built.adapter.nextResponseBody = {
            'character_variant': 'diverse',
            'primary_goal': 'reduce_waste',
            'nutrition_personalization_enabled': true,
            'updated_at': '2026-09-27T00:00:00+00:00',
          };
          final repo = ProfileRepository(
            built.client,
            AuthRepository(built.client),
          );

          await repo.patchExperienceProfile(
            characterVariant: CharacterVariant.diverse,
            primaryGoal: PrimaryGoal.reduceWaste,
            nutritionPersonalizationEnabled: true,
          );

          expect(built.adapter.lastBody, {
            'character_variant': 'diverse',
            'primary_goal': 'reduce_waste',
            'nutrition_personalization_enabled': true,
          });
        },
      );

      test('supplying nothing sends an empty body', () async {
        final built = _makeClient();
        built.adapter.nextResponseBody = {
          'character_variant': null,
          'primary_goal': null,
          'nutrition_personalization_enabled': null,
          'updated_at': '2026-09-27T00:00:00+00:00',
        };
        final repo = ProfileRepository(
          built.client,
          AuthRepository(built.client),
        );

        await repo.patchExperienceProfile();

        expect(built.adapter.lastBody, isEmpty);
      });
    },
  );
}
