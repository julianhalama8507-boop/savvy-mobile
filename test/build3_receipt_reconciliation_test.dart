import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';
import 'package:savvy/features/purchases/widgets/purchase_success_view.dart';
import 'package:savvy/features/purchases/widgets/reconciliation_dialogs.dart';

/// Build 3 closure - one real shopping trip is ONE purchase. When the backend
/// cannot tell on its own whether (or how) a confirmed receipt belongs to a
/// purchase that already exists, it writes nothing and the app ASKS; the
/// user's answer travels with the same confirmation. The app never decides.

class _Purchases implements PurchasesRepository {
  final List<Map<String, dynamic>> bodies = [];

  /// Answers in order; an [Object] that is not a result is thrown.
  final List<Object> script = [];

  @override
  Future<PurchaseConfirmResult> confirmPurchase(
    String workspaceId,
    PurchaseDraft draft,
  ) async {
    bodies.add(draft.toConfirmRequestJson());
    final next = script.removeAt(0);
    if (next is PurchaseConfirmResult) return next;
    throw next;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PurchaseConfirmResult _result({bool reconciled = false, String id = 'p-1'}) =>
    PurchaseConfirmResult(
      id: id,
      workspaceId: 'ws-1',
      occurredAt: DateTime.utc(2026, 10, 9, 12),
      lines: const [],
      replayed: false,
      reconciled: reconciled,
    );

ApiException _conflict(Map<String, dynamic> detail) =>
    ApiException(message: 'Konflikt', statusCode: 409, detail: detail);

const _choiceDetail = <String, dynamic>{
  'code': 'reconciliation_choice_required',
  'message': 'Dieser Kassenbon könnte zu einem bereits erfassten Einkauf gehören.',
  'candidates': [
    {
      'purchase_id': 'trip-1',
      'occurred_at': '2026-10-09T12:32:00+00:00',
      'origin': 'shopping_finish',
      'line_count': 2,
      'matched_line_count': 0,
      'strength': 'plausible',
      'already_reconciled': false,
      'item_names': ['Nudeln', 'Reis'],
    },
    {
      'purchase_id': 'trip-0',
      'occurred_at': '2026-10-08T09:00:00+00:00',
      'origin': 'shopping_finish',
      'line_count': 1,
      'matched_line_count': 1,
      'strength': 'plausible',
      'already_reconciled': true,
      'item_names': ['Milch'],
    },
  ],
};

const _linesDetail = <String, dynamic>{
  'code': 'reconciliation_lines_unresolved',
  'message': 'Bitte ordne die Artikel des Kassenbons deinem Einkauf zu.',
  'purchase_id': 'trip-1',
  'unresolved_receipt_lines': [
    {
      'index': 0,
      'item_name': 'Spaghetti',
      'amount': 500,
      'unit': 'g',
      'line_total': 1.49,
      'suggested_purchase_line_id': null,
    },
    {
      'index': 1,
      'item_name': 'Reiswaffeln',
      'amount': 100,
      'unit': 'g',
      'line_total': 1.19,
      'suggested_purchase_line_id': 'line-rice',
    },
  ],
  'open_purchase_lines': [
    {'purchase_line_id': 'line-pasta', 'item_name': 'Nudeln', 'amount': 450, 'unit': 'g', 'line_total': null},
    {'purchase_line_id': 'line-rice', 'item_name': 'Reis', 'amount': 400, 'unit': 'g', 'line_total': null},
  ],
};

ProviderContainer _container(_Purchases repo) {
  final container = ProviderContainer(
    overrides: [
      purchasesRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    ],
  );
  addTearDown(container.dispose);
  container.listen(purchaseDraftControllerProvider, (_, _) {});
  return container;
}

PurchaseDraftController _controllerWithTwoLines(ProviderContainer container) {
  return container.read(purchaseDraftControllerProvider.notifier)
    ..addManualLine(itemName: 'Spaghetti', amount: 500, unit: 'g', lineTotal: 1.49, isFood: true)
    ..addManualLine(itemName: 'Reiswaffeln', amount: 100, unit: 'g', lineTotal: 1.19, isFood: true);
}

void main() {
  group('contract', () {
    test('the two questions are parsed; anything else is not a question', () {
      final choice = ReconciliationQuestion.fromDetail(_choiceDetail);
      expect(choice, isA<PurchaseChoiceQuestion>());
      final candidates = (choice! as PurchaseChoiceQuestion).candidates;
      expect([for (final c in candidates) c.purchaseId], ['trip-1', 'trip-0']);
      expect(candidates.first.itemNames, ['Nudeln', 'Reis']);
      expect(candidates.last.alreadyReconciled, isTrue);

      final mapping = ReconciliationQuestion.fromDetail(_linesDetail);
      expect(mapping, isA<LineMappingQuestion>());
      final lines = mapping! as LineMappingQuestion;
      expect(lines.purchaseId, 'trip-1');
      expect([for (final u in lines.unresolved) (u.index, u.itemName)], [
        (0, 'Spaghetti'),
        (1, 'Reiswaffeln'),
      ]);
      expect(lines.unresolved.last.suggestedPurchaseLineId, 'line-rice');
      expect([for (final o in lines.openLines) o.purchaseLineId], [
        'line-pasta',
        'line-rice',
      ]);

      expect(ReconciliationQuestion.fromDetail(null), isNull);
      expect(
        ReconciliationQuestion.fromDetail(const {'code': 'ai_busy'}),
        isNull,
      );
      expect(
        ReconciliationQuestion.fromDetail(const {
          'code': 'reconciliation_choice_required',
          'candidates': <dynamic>[],
        }),
        isNull,
        reason: 'no candidate = nothing to ask',
      );
    });

    test('the answers are sent only when the user gave them', () {
      const line = PurchaseDraftLine(
        id: 'l1',
        source: PurchaseLineSource.receipt,
        itemName: 'Spaghetti',
        amount: 500,
        unit: 'g',
      );
      const draft = PurchaseDraft(lines: [line], idempotencyKey: 'k');
      final plain = draft.toConfirmRequestJson();
      expect(plain.containsKey('reconcile_with_purchase_id'), isFalse);
      expect(plain.containsKey('reconcile_as_new'), isFalse);
      final plainLine = (plain['lines'] as List).single as Map<String, dynamic>;
      expect(plainLine.containsKey('reconciles_purchase_line_id'), isFalse);
      expect(plainLine.containsKey('bought_in_addition'), isFalse);

      final answered =
          draft
              .copyWith(
                reconcileWithPurchaseId: 'trip-1',
                lines: [line.copyWith(reconcilesPurchaseLineId: 'line-pasta')],
              )
              .toConfirmRequestJson();
      expect(answered['reconcile_with_purchase_id'], 'trip-1');
      expect(
        ((answered['lines'] as List).single
            as Map<String, dynamic>)['reconciles_purchase_line_id'],
        'line-pasta',
      );

      final asNew =
          draft
              .copyWith(clearReconciliation: true, reconcileAsNew: true)
              .toConfirmRequestJson();
      expect(asNew['reconcile_as_new'], isTrue);
      expect(asNew.containsKey('reconcile_with_purchase_id'), isFalse);
    });

    test('a reconciled answer is recognised', () {
      final reconciled = PurchaseConfirmResult.fromJson(const {
        'id': 'trip-1',
        'workspace_id': 'ws-1',
        'occurred_at': '2026-10-09T12:32:00+00:00',
        'lines': <dynamic>[],
        'replayed': false,
        'reconciled': true,
      });
      expect(reconciled.reconciled, isTrue);
      final older = PurchaseConfirmResult.fromJson(const {
        'id': 'p',
        'workspace_id': 'ws-1',
        'occurred_at': '2026-10-09T12:32:00+00:00',
        'lines': <dynamic>[],
      });
      expect(older.reconciled, isFalse);
    });
  });

  group('controller', () {
    test('being asked is not a failure and confirms nothing', () async {
      final repo = _Purchases()..script.add(_conflict(_choiceDetail));
      final container = _container(repo);
      final controller = _controllerWithTwoLines(container);

      expect(await controller.confirm(), isNull);
      final state = container.read(purchaseDraftControllerProvider);
      expect(state.reconciliationQuestion, isA<PurchaseChoiceQuestion>());
      expect(state.submitError, isNull);
      expect(state.confirmResult, isNull);
      expect(state.isSubmitting, isFalse);
      // The app sent no opinion of its own.
      expect(repo.bodies.single.containsKey('reconcile_with_purchase_id'), isFalse);
      expect(repo.bodies.single.containsKey('reconcile_as_new'), isFalse);
    });

    test('the chosen purchase is sent with the SAME confirmation', () async {
      final repo =
          _Purchases()
            ..script.addAll([
              _conflict(_choiceDetail),
              _result(reconciled: true, id: 'trip-1'),
            ]);
      final container = _container(repo);
      final controller = _controllerWithTwoLines(container);
      await controller.confirm();

      final result = await controller.answerPurchaseChoice('trip-1');
      expect(result!.reconciled, isTrue);
      expect(repo.bodies, hasLength(2));
      expect(repo.bodies[1]['reconcile_with_purchase_id'], 'trip-1');
      expect(repo.bodies[1].containsKey('reconcile_as_new'), isFalse);
      // Same key and same lines: the answer is an addition, not a new request.
      expect(repo.bodies[1]['idempotency_key'], repo.bodies[0]['idempotency_key']);
      expect(repo.bodies[1]['lines'], repo.bodies[0]['lines']);
      expect(
        container.read(purchaseDraftControllerProvider).reconciliationQuestion,
        isNull,
      );
    });

    test('"Neuer Einkauf" is sent as the user\'s explicit answer', () async {
      final repo =
          _Purchases()..script.addAll([_conflict(_choiceDetail), _result()]);
      final container = _container(repo);
      final controller = _controllerWithTwoLines(container);
      await controller.confirm();

      final result = await controller.answerPurchaseChoice(null);
      expect(result!.reconciled, isFalse);
      expect(repo.bodies[1]['reconcile_as_new'], isTrue);
      expect(repo.bodies[1].containsKey('reconcile_with_purchase_id'), isFalse);
    });

    test('the line mapping is sent per receipt line', () async {
      final repo =
          _Purchases()
            ..script.addAll([
              _conflict(_choiceDetail),
              _conflict(_linesDetail),
              _result(reconciled: true, id: 'trip-1'),
            ]);
      final container = _container(repo);
      final controller = _controllerWithTwoLines(container);
      await controller.confirm();
      await controller.answerPurchaseChoice('trip-1');

      final question =
          container.read(purchaseDraftControllerProvider).reconciliationQuestion;
      expect(question, isA<LineMappingQuestion>());

      // Spaghetti IS the pasta on the list; the rice waffles were extra.
      final result = await controller.answerLineMapping(
        question! as LineMappingQuestion,
        const {0: 'line-pasta', 1: null},
      );
      expect(result!.reconciled, isTrue);
      final lines = (repo.bodies[2]['lines'] as List).cast<Map<String, dynamic>>();
      expect(lines[0]['item_name'], 'Spaghetti');
      expect(lines[0]['reconciles_purchase_line_id'], 'line-pasta');
      expect(lines[0].containsKey('bought_in_addition'), isFalse);
      expect(lines[1]['item_name'], 'Reiswaffeln');
      expect(lines[1]['bought_in_addition'], isTrue);
      expect(lines[1].containsKey('reconciles_purchase_line_id'), isFalse);
      expect(repo.bodies[2]['reconcile_with_purchase_id'], 'trip-1');
    });

    test('a trip\'s own receipt carries the purchase from the start', () async {
      final repo = _Purchases()..script.add(_result(reconciled: true, id: 'trip-9'));
      final container = _container(repo);
      final controller =
          _controllerWithTwoLines(container)..reconcileWithPurchase('trip-9');
      await controller.confirm();
      expect(repo.bodies.single['reconcile_with_purchase_id'], 'trip-9');
    });

    test('closing the question confirms nothing', () async {
      final repo = _Purchases()..script.add(_conflict(_choiceDetail));
      final container = _container(repo);
      final controller = _controllerWithTwoLines(container);
      await controller.confirm();
      controller.dismissReconciliationQuestion();
      final state = container.read(purchaseDraftControllerProvider);
      expect(state.reconciliationQuestion, isNull);
      expect(state.confirmResult, isNull);
      expect(repo.bodies, hasLength(1));
      expect(state.draft.lines, hasLength(2), reason: 'the review is kept');
    });

    test('any other conflict stays an honest error', () async {
      final repo =
          _Purchases()
            ..script.add(const ApiException(message: 'Schon verwendet', statusCode: 409));
      final container = _container(repo);
      final controller = _controllerWithTwoLines(container);
      await controller.confirm();
      final state = container.read(purchaseDraftControllerProvider);
      expect(state.reconciliationQuestion, isNull);
      expect(state.submitError, 'Schon verwendet');
    });
  });

  group('dialogs', () {
    Future<T?> open<T>(
      WidgetTester tester,
      Future<T?> Function(BuildContext context) show,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      T? answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async => answer = await show(context),
                      child: const Text('open'),
                    ),
                  ),
                ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      addTearDown(() => answer);
      return Future.value(answer);
    }

    final choice =
        ReconciliationQuestion.fromDetail(_choiceDetail)! as PurchaseChoiceQuestion;
    final mapping =
        ReconciliationQuestion.fromDetail(_linesDetail)! as LineMappingQuestion;

    testWidgets('which purchase: candidates, a taken one, and "Neuer Einkauf"', (
      tester,
    ) async {
      PurchaseChoiceAnswer? answer;
      await open<void>(tester, (context) async {
        answer = await showPurchaseChoiceDialog(context, choice);
      });
      expect(find.text('Gehört dieser Bon zu einem Einkauf?'), findsOneWidget);
      expect(find.text('Nudeln, Reis'), findsOneWidget);
      expect(find.text('Hat bereits einen Kassenbon.'), findsOneWidget);
      // A purchase that already has a receipt cannot be picked.
      final taken = tester.widget<ListTile>(
        find.byKey(const Key('reconciliation-candidate-trip-0')),
      );
      expect(taken.enabled, isFalse);

      await tester.tap(find.byKey(const Key('reconciliation-candidate-trip-1')));
      await tester.pumpAndSettle();
      expect(answer!.purchaseId, 'trip-1');
    });

    testWidgets('a trip another member finished is shown but cannot be picked', (
      tester,
    ) async {
      final theirs =
          ReconciliationQuestion.fromDetail({
                'code': 'reconciliation_choice_required',
                'message': 'x',
                'candidates': [
                  {
                    'purchase_id': 'their-trip',
                    'occurred_at': '2026-10-09T12:32:00+00:00',
                    'line_count': 2,
                    'already_reconciled': false,
                    'other_member': true,
                    'item_names': ['Nudeln', 'Reis'],
                  },
                ],
              })!
              as PurchaseChoiceQuestion;
      expect(theirs.candidates.single.otherMember, isTrue);
      expect(theirs.candidates.single.selectable, isFalse);
      // An older backend that does not send the flag: an ordinary own trip.
      expect(choice.candidates.first.otherMember, isFalse);
      expect(choice.candidates.first.selectable, isTrue);

      PurchaseChoiceAnswer? answer = const PurchaseChoiceAnswer('sentinel');
      await open<void>(tester, (context) async {
        answer = await showPurchaseChoiceDialog(context, theirs);
      });
      expect(
        find.textContaining('Ein anderes Haushaltsmitglied hat vor Kurzem'),
        findsOneWidget,
      );
      expect(find.textContaining('nur diese Person kann den Bon'), findsOneWidget);
      final tile = tester.widget<ListTile>(
        find.byKey(const Key('reconciliation-candidate-their-trip')),
      );
      expect(tile.enabled, isFalse);
      expect(tester.takeException(), isNull);
      // Tapping it answers nothing; the explicit way out still works.
      await tester.tap(
        find.byKey(const Key('reconciliation-candidate-their-trip')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reconciliation-choice-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('reconciliation-new-purchase')));
      await tester.pumpAndSettle();
      expect(answer, isNotNull);
      expect(answer!.purchaseId, isNull);
    });

    testWidgets('"Neuer Einkauf" and closing are different answers', (
      tester,
    ) async {
      PurchaseChoiceAnswer? answer;
      var returned = false;
      await open<void>(tester, (context) async {
        answer = await showPurchaseChoiceDialog(context, choice);
        returned = true;
      });
      await tester.tap(find.byKey(const Key('reconciliation-new-purchase')));
      await tester.pumpAndSettle();
      expect(returned, isTrue);
      expect(answer, isNotNull);
      expect(answer!.purchaseId, isNull, reason: 'explicitly a new purchase');

      returned = false;
      answer = const PurchaseChoiceAnswer('sentinel');
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(returned, isTrue);
      expect(answer, isNull, reason: 'closed = no answer at all');
    });

    testWidgets('which line: nothing is confirmed until every line is answered', (
      tester,
    ) async {
      Map<int, String?>? answers;
      await open<void>(tester, (context) async {
        answers = await showLineMappingDialog(context, mapping);
      });
      FilledButton confirm() => tester.widget<FilledButton>(
        find.byKey(const Key('reconciliation-lines-confirm')),
      );
      // The suggested (related) line is preselected VISIBLY for line 1; line 0
      // has no suggestion and stays open - so the button is disabled.
      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byKey(const Key('reconciliation-line-1')),
            )
            .value,
        'line-rice',
      );
      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byKey(const Key('reconciliation-line-0')),
            )
            .value,
        isNull,
      );
      expect(confirm().onPressed, isNull);

      // "Reis" is shown exactly once so far: as line 1's selected value.
      expect(find.textContaining('ist „Reis“'), findsOneWidget);
      await tester.tap(find.byKey(const Key('reconciliation-line-0')));
      await tester.pumpAndSettle();
      // The rice line is already taken by line 1: the opened menu of line 0
      // offers only the pasta line and "zusätzlich gekauft" - no second "Reis".
      expect(find.textContaining('ist „Reis“'), findsOneWidget);
      await tester.tap(find.textContaining('ist „Nudeln“').last);
      await tester.pumpAndSettle();
      expect(confirm().onPressed, isNotNull);

      // The user corrects the suggestion: the rice waffles were extra.
      await tester.tap(find.byKey(const Key('reconciliation-line-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('zusätzlich gekauft').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reconciliation-lines-confirm')));
      await tester.pumpAndSettle();

      expect(answers, {0: 'line-pasta', 1: null});
    });

    testWidgets('the success view says what a reconciliation did', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PurchaseSuccessView(
            result: _result(reconciled: true),
            onDone: () {},
          ),
        ),
      );
      expect(find.text('Mit deinem Einkauf abgeglichen'), findsOneWidget);
      expect(find.textContaining('Nichts doppelt gebucht'), findsOneWidget);
      expect(find.textContaining('Artikel in deiner Küche'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: PurchaseSuccessView(result: _result(), onDone: () {}),
        ),
      );
      expect(find.text('Kauf bestätigt'), findsOneWidget);
      expect(find.textContaining('Nichts doppelt gebucht'), findsNothing);
    });

    testWidgets(
      'the success view states a corrected quantity, an unresolved unit and a '
      'respected expense deletion - and nothing of it otherwise',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final enriched = PurchaseConfirmResult.fromJson({
          'id': 'p-1',
          'workspace_id': 'ws-1',
          'occurred_at': '2026-10-09T12:00:00Z',
          'replayed': false,
          'reconciled': true,
          'finance_suppressed': true,
          'food_expense_id': null,
          'food_expense_amount': null,
          'lines': [
            {'id': 'l-1', 'item_name': 'Nudeln', 'quantity_reconciliation': 'corrected'},
            {'id': 'l-2', 'item_name': 'Pfeffer', 'quantity_reconciliation': 'established'},
            {'id': 'l-3', 'item_name': 'Milch', 'quantity_reconciliation': 'unresolved'},
            {'id': 'l-4', 'item_name': 'Reis', 'quantity_reconciliation': 'same'},
            {'id': 'l-5', 'item_name': 'Linsen', 'quantity_reconciliation': 'stock_gone'},
            {'id': 'l-6', 'item_name': 'Butter'},
          ],
        });
        expect(enriched.financeSuppressed, isTrue);
        expect(enriched.quantityCorrectedCount, 2);
        expect(enriched.quantityUnresolvedCount, 1);

        await tester.pumpWidget(
          MaterialApp(
            home: PurchaseSuccessView(result: enriched, onDone: () {}),
          ),
        );
        expect(
          find.text('Vorrat bei 2 Artikeln an die Menge vom Bon angepasst'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Bei 1 Artikel passt die Einheit vom Bon nicht'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Nicht in Finanzen gebucht'),
          findsOneWidget,
        );
        expect(find.textContaining('Lebensmittel erfasst'), findsNothing);
        expect(tester.takeException(), isNull, reason: 'no overflow on a phone');

        // An ordinary result (and an older backend that sends none of the new
        // fields) shows none of it.
        final plain = _result(reconciled: true);
        expect(plain.financeSuppressed, isFalse);
        expect(plain.quantityCorrectedCount, 0);
        expect(plain.quantityUnresolvedCount, 0);
        await tester.pumpWidget(
          MaterialApp(home: PurchaseSuccessView(result: plain, onDone: () {})),
        );
        expect(
          find.byKey(const Key('purchase-success-quantity-corrected')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('purchase-success-quantity-unresolved')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('purchase-success-finance-suppressed')),
          findsNothing,
        );
      },
    );
  });
}
