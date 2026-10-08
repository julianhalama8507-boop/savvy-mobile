# BUILD 3 OVERNIGHT PROGRESS (canonical; resume here after any context compaction)

Resume rule: read this file first, continue at the first phase not marked DONE.
Written while the work was uncommitted; statements such as "nothing committed" describe that time.
Nothing in here was deployed, migrated on production or uploaded to TestFlight.

## State
- Started: 2026-10-07
- Backend: local checkout of GitHub `savvy-backendV2`
  branch `julianhalama8507/pol-57-premium-onboarding-v2-pre-beta-product-polish`, HEAD at start `57ac143e5205093bbe4ee5e3519ca3ae1ba1dbb9`
- Mobile: local checkout of GitHub `savvy-mobile`
  same branch, HEAD at start `10b2de2f18ffc5eb75ea0d677fd3e2aaeed69c3a`
- Pre-existing dirty files (NOT mine, preserved, never commit): mobile `.idea/*` (5), `android/gradle.properties` (JVM heap 8G->2G), `.serena/` in both repos.
- Alembic head at start: `0036_inventory_tracking` (single head).
- Mobile version at start: `1.0.0+1` in pubspec (TestFlight Build 2 was built with an external build number).
- Host: Windows 11 (Git Bash). iOS compile/archive, real microphone and real camera proof are EXTERNAL gates.
- Tooling: backend virtualenv (Python 3.14.7), disposable PostgreSQL test container, Flutter 3.44.8.

## Phase status
STATUS: CODE COMPLETE / HARDWARE GATES REMAIN (nothing committed, nothing pushed, nothing deployed)
CLOSURE RUN (2026-10-08): the two open P0 items and the analyzer are closed - see "Build 3 closure run"
at the end of this file. Its results supersede the "Final validation" numbers and the two matching
"Open risks" entries below.
FINAL INTEGRITY RUN (2026-10-08): receipt quantity -> Inventory and "a deleted expense stays deleted" are
closed - see "Build 3 final integrity closure" at the very end. Its gate numbers are the current ones.

| Phase | Status |
|---|---|
| 0 Audit | DONE |
| 1 Domain contracts / data model design | DONE |
| 2 Migrations + backend shared truth | DONE (0037 / 0038 / 0039, single head) |
| 3 Recipe / package / spice / meal-prep | DONE backend + mobile |
| 4 Global recipe catalog + learning | DONE backend + mobile (global recipes, own versions, shared receipt suggestions) |
| 5 Shopping / purchase / finance | DONE backend + mobile (optional confirmed price per row) |
| 6 Future planning / date-aware Today | DONE backend + mobile (date strip, today + 5) |
| 7 Receipt / barcode / internal camera | PARTIAL: one-tap scanner (own UI, torch, lifecycle) and one-tap receipt photo DONE; a custom POLAWARE receipt camera surface was NOT built (system capture view kept) |
| 8 Native voice root cause / fix | DONE in code (backend diagnostics + budget, app permission / lifecycle / interruption / error mapping); REAL MICROPHONE PROOF is a manual TestFlight gate |
| 9 Flutter UX / polish | DONE (title hierarchy, fullscreen clipping, urgency icons, package language) |
| 10 Recipe Contract v2 + batch importer | DONE (docs/recipe-contract/RECIPE_CONTRACT_V2.md, tools/recipe_batch + README); Wave A v3 batch prepared, NOT published |
| 11 Beta XLSX export | DONE backend (operator allow-list) |
| 12 Test performance | DONE (pytest-xdist, explicit grouping, CI step, docs/build3/TESTING.md) |
| 13 Full validation / build number / report | DONE on this host (see Final validation); device gates in BUILD3_DEVICE_QA.md |

## Phase 0 findings (code truth)
- Backend ~34.6k lines, 131 test modules, CI = one serial `pytest -q` job. `pytest.ini` minimal, no xdist.
- `tests/conftest.py` creates ONE uniquely named disposable database per pytest PROCESS -> xdist workers are isolated by construction (to be verified in Phase 12).
- Existing and reusable: `portioning_policy` (flex_10/whole/fixed/culinary), `inventory_tracking` (quantity/presence/untracked), `MealVariant`/`MealVariantLine`, `UserRecipeVariant`, `ShoppingNeed` + fulfilment ledger, `ProcurementProfile` (confirmed package size per workspace/product/dimension), canonical `PurchaseTransaction`/`PurchaseLine`/`PriceObservation`, `ReceiptProductAlias` (workspace) + `ProductAliasObservation` (anonymous, never read), meal prep follow-ups (`prepared_from_meal_id`, migration 0033), `week_preview`, openpyxl dependency.
- ROOT CAUSE Finance-not-updating: `shopping/northstar_finish.py` writes Inventory + fulfilment ledger ONLY - no `PurchaseTransaction`, no `FoodExpense`, no `PriceObservation`. Mobile always sends `price_per_unit: null`.
- ROOT CAUSE Wave A invisible: recipe reads are `Recipe.workspace_id == ws` only; catalog entries become visible only via per-workspace import.
- ROOT CAUSE meal prep shows one meal: every follow-up lunch gets its OWN one-portion variant, own ShoppingNeeds and own deduction on Done (raw ingredients deducted once per day).
- ROOT CAUSE "DEIN ESSEN" small green title: `MealSurfaceBody` uses `WorldCardHeader` default style (labelMedium + accent); Shopping passes headlineSmall w800.
- ROOT CAUSE Food fullscreen left clipping: `WorldCardFullscreenPage` forces the content into an `OverflowBox` of `dest.width - framePadding` aligned top-RIGHT, but `WorldSurfaceCard` also has a 1 px border on each side, so the content is 2 px wider than the real inner box and is clipped on the LEFT. Shopping/Finance hide it because they use `framePadding: zero` + inner padding.
- Presence needs today aggregate by (product, dimension): "Pfeffer 3 ml" and "Pfeffer 1 g" can appear as two rows with silly amounts.
- Wave A dataset is a prepared JSON (`catalog_data/northstar_wave_a_2026_10_04.json`, version 2 per record); 33 lines carry role `seasoning` but that role also covers sugar, fresh herbs, mustard, capers - NOT usable as "spice".

## Decisions (Phase 1)
D1 Ingredient semantic: new explicit authored closed vocabulary `ingredient_kind` = `food | pantry | spice | untracked` (NULL = legacy/unclassified) on catalog ingredient -> recipe ingredient -> variant line -> ShoppingNeed. `inventory_tracking` stays the stock mechanism; consistency: spice/pantry => presence, untracked => untracked, food => quantity/NULL. Never inferred from a name. Product-level registry `PRODUCT_KINDS` (exact canonical key) for non-recipe paths (voice "Ich brauche Pfeffer").
D2 Spice presentation: API exposes `ingredient_kind` + `show_quantity`; internal quantity is kept. Spice/presence shopping = ONE row per product "1 Packung" (count of containers, no invented size).
D3 Three quantities: authored (Recipe line) / executable (MealVariantLine.quantity) / procurement (projection). New authored `execution_policy` (`whole_package`), variant line snapshot `authored_quantity` + `package_count/size/unit/source`; package rounding only from a confirmed `ProcurementProfile`. `MealVariant.nutrition_precision` = exact | recalculated | uncertain.
D4 Meal prep: ONE batch variant on the cooking meal (`MealVariant.batch_portions`), follow-ups carry no raw-ingredient variant; raw ingredients deducted once at the cooking meal's Done; follow-up Done = nutrition only.
D5 Global recipes: published catalog entries are materialized ONCE as global canonical `Recipe` rows (`workspace_id IS NULL`, `source_catalog_key`, `catalog_version`, `catalog_published`); read paths union workspace + global; writes on a global recipe create/update the user's `UserRecipeVariant` (revisioned, never deleted).
D6 Global receipt learning: `global_product_aliases` aggregated per (merchant_key, label_normalized, product_key) from confirmed lines; resolution = exactly one active product -> confirmed suggestion, more than one -> conflicted (suggestion-only). Precedence: barcode correction -> barcode catalog -> workspace alias -> global alias -> raw OCR. No user identity in the table; `ProductAliasObservation` stays the evidence trail.
D7 Purchase truth: Northstar finish is routed through the canonical Purchase service (one transaction: Purchase + lines + Inventory + Need fulfilment + PriceObservation + FoodExpense for confirmed-price food lines). Unknown price stays NULL; no fabricated spending. Idempotency = uuid5(finish_key).
D8 Future planning: reuse `week_preview`/`ensure_slot`; one horizon endpoint (today..+5, APP_TIMEZONE business day); replacing a future meal uses the existing variant replacement (cancels old Needs, creates new).
D9 XLSX export + recipe publish: operator-only endpoints authorised by an env-configured allow-list of user ids (no hard-coded ids).
D10 Importer: `tools/recipe_batch` Python CLI extending the existing `catalog_importer` (no second import ecosystem).

## Migrations added
- `0037_build3_ingredient_execution` <- `0036_inventory_tracking` (ingredient_kind, execution_policy, variant line package snapshot, meal_variants.batch_portions + nutrition_precision, shopping_needs.ingredient_kind)
- `0038_build3_global_recipes` <- `0037_build3_ingredient_execution` (recipes.workspace_id nullable = global canonical recipe, catalog_version, catalog_published, revisioned user_recipe_variants)
- `0039_build3_purchase_learning` <- `0038_build3_global_recipes` (purchase_transactions.origin, purchase_lines.fulfilled_shopping_need_ids, global_product_aliases + deterministic back-fill from product_alias_observations)

## Files changed / new
Backend NEW: alembic 0037/0038/0039, `savvy/domain/recipes/{package_execution,scope,global_catalog,user_variant_service}.py`
Backend CHANGED: recipes/{models,catalog_models,variant_models,portioning,portioning_policy,catalog_importer,service,schemas,router}.py, meals/{variant_service,northstar_meal_service,northstar_meal_schemas,northstar_meal_router,decision_service,service,need_reconcile}.py, shopping/{need_models,need_service,projection,projection_service,northstar_schemas,router,service}.py, purchases/models.py, today/{decision,planned_focus}.py, commands/service.py, preferences/router.py, tests/conftest.py, pytest.ini
Backend DELETED: `savvy/domain/meals/catalog_fallback.py` (superseded by global recipes)
Tests CHANGED: test_migration_lifecycle (head const + TestBuild3Migrations), test_recipe_catalog_wave_a (presence rows), test_northstar_shopping_projection (field contract), test_northstar_meal_surface (variant revisions, batch meal prep), test_northstar_slot_catalog_fallback (global catalog), test_command_prepare_execute

More backend NEW (since the first checkpoint): `savvy/domain/purchases/global_learning.py`, `savvy/domain/operator/{__init__,deps,beta_export,xlsx_writer,router}.py`, `tests/test_build3_food_execution.py`, `tests/test_build3_purchase_learning.py`
More backend CHANGED: shopping/northstar_finish.py (rewritten on top of purchases.service.stage_purchase_uncommitted), purchases/{service,schemas,router,receipt_memory}.py, commands/{service,schemas}.py, ai/{command_intent,command_fast_path,provider}.py, catalog.py (PRODUCT_KINDS), config.py (OPERATOR_USER_IDS, BETA_EXPORT_PSEUDONYM_KEY), main.py, .env.example
Voice pantry: new intent `mark_pantry_missing` (fast path only for registered PRODUCT_KINDS; executes without confirmation; "ist leer" also consumes own/household stock).
STILL TO DO backend: Wave A v3 dataset with `ingredient_kind`, `tools/recipe_batch` importer CLI + tests (S21-S23), Recipe Contract v2 doc, regenerate `openapi/savvy.openapi.json` (`.venv/Scripts/python.exe tools/export_openapi.py`), voice backend audit, full suite, xdist benchmark.

Design notes for resuming:
- Tests run with an autouse fixture `_isolated_global_recipe_pool` (conftest) that neutralizes global materialization; opt in with `@pytest.mark.global_catalog`.
- Scripted multi-edit helper: scratchpad `patchlib.py` (`Patch().sub/append/commit`), run with `PYTHONPATH=<scratchpad> .venv/Scripts/python.exe <script>`. Heredocs must not contain an odd number of single quotes.
- Presence rows in the projection: `dimension=presence`, `unit=Stk`, `buy_amount=1`, `packages_to_buy=1`, no package size; allocations carry `presence=true`.
- Meal prep: cooking item has ONE batch variant (`batch_portions`), follow-ups have `prepared_from_meal_id` and NO variant (`is_prepared_portion`).

## Targeted tests run
- `pytest tests/test_migration_lifecycle.py -k Build3` -> 6 passed (181 s)
- 19-module recipe/meal/shopping group before test updates -> 54 failed / 613 passed (expected: pool contamination + contract changes)
- after isolation fixture + contract updates: wave_a + meal_surface + slot_catalog_fallback + shopping_projection + command_prepare_execute -> 338 passed
- shopping/purchase group (phase3 side effects + transactions, projection, purchase_transactions, receipt_memory, price_observations, receipt_to_purchase, command_transactions) -> 276 passed / 3 failed, all 3 intended contract changes, updated -> green
- `pytest tests/test_build3_food_execution.py` -> 49 passed
- `pytest tests/test_build3_purchase_learning.py` -> 36 passed (3 consecutive runs)

## Failures discovered / fixed
- The Phase 0 baseline full run was contaminated by my edits (migration tests spawn alembic subprocesses that read the working tree) and slowed by parallel test runs; it was stopped. A clean before/after timing is taken in Phase 12.
- `ck_recipes_scope` vs `ck_recipes_global_shape`: Postgres names either; the lifecycle test accepts the common prefix.
- openpyxl spools every sheet through a temp file; on this Windows host those files are randomly locked (PermissionError / WinError 32) -> export failed at random. Replaced by a dependency-free in-memory XLSX writer (`operator/xlsx_writer.py`); openpyxl is only used to READ the result in tests.
- In the shared `db_session` fixture a service-level `rollback()` discards the WHOLE test (join mode rollback_only). Tests that must observe a rollback use a really-committing world (`CommittedWorld` in test_build3_purchase_learning.py, same idea as test_northstar_phase3_transactions.py).

## Remaining external gates
- iOS build/archive/TestFlight (needs macOS + Xcode + Apple account)
- Real iPhone microphone + camera proof
- Production deploy, production migrations, production recipe publish (no production credentials in this environment)

---

## Final validation (2026-10-08, this Windows host)

Backend (`savvy-backend`), final code:
- Full suite, serial: 2818 passed, 0 failed, 1532 s.
- Full suite, `-n 4 --dist=loadgroup`: 2818 passed, 0 failed, 796 s. Also green with `-n 2` (927 s),
  `-n 8` (649 s) and `-n 4 --dist=loadfile` (1603 s).
- Migration lifecycle: part of every run above (27 tests, real Alembic subprocesses). Alembic: one head,
  `0039_build3_purchase_learning`.
- OpenAPI snapshot regenerated; `tests/test_openapi_snapshot.py` green in every run above.
- Mobile contract gate against that snapshot: 116 callsites / 116 operations, PASS.

Mobile (`savvy-mobile`), final code: see FLUTTER_RESULT below.

- `flutter test` (full): 1476 passed, 0 failed, 457 s.
- `flutter analyze`: 2 infos, both pre-existing (`lib/core/observability/analytics_events.dart` lines 225 and
  387, `curly_braces_in_flow_control_structures`); no warning, no error, none introduced by Build 3. The
  command therefore still exits non-zero, as it did before Build 3.
- `flutter build apk --debug`: built `build/app/outputs/flutter-apk/app-debug.apk` (Gradle prints a
  Kotlin Gradle Plugin version notice; not a failure).
- `tool/api_contract` unit tests: 43 passed. `pubspec.lock` unchanged. Build number: `1.0.0+3`.
- iOS: no build possible on this host.

## Earlier failures of this run and what they were
- 8 failures in the first full backend run: 6 x new tests counting rows another (older, real-commit) test
  file leaves in the per-session database -> assertions scoped to the test's own workspace; 1 x the closed
  intent vocabulary test -> `mark_pantry_missing` added on purpose; 1 x OpenAPI snapshot stale after a
  docstring edit -> regenerated.
- 2 failures in the first full Flutter run, both in tests: a record compared against a matcher; two
  tooltip strings that changed with the one-tap capture controls.

## Existing tests whose expectation was changed on purpose (not weakened)
- Backend: `test_command_intent_layer` (closed vocabulary +1), `test_northstar_phase3_side_effects`
  (event correlation key = purchase id), `test_receipt_memory` (confirmation_count; shared alias),
  `test_recipe_catalog_wave_a` / `test_northstar_shopping_projection` (presence rows, new fields),
  `test_northstar_meal_surface` (batch meal prep, variant revisions), `test_northstar_slot_catalog_fallback`
  (rewritten for the global catalog), `test_migration_lifecycle` (expected head).
- Mobile: `world_card_food` / `root_shell_pager` ("Dein Essen" title; "Heute" is now a date pill),
  `world_card_shopping` (urgency is never red; icon + semantics instead of a text tag),
  `northstar_shopping_screen` (package language; estimate labelled "ca."), `capture_entries` (rewritten:
  one tap, no chooser), `voice_capture_zone` (specific unavailable message; new tooltips).

## External gates (not done here, cannot be done here)
- Commit / push / PR: not authorized, not done.
- Deploy backend + run migrations 0037-0039 on production: not done.
- Publish the Wave A contract-v2 batch (version 3): not done - no production credentials on this host.
- iOS build / TestFlight upload: not possible on Windows.
- Physical iPhone checks: `BUILD3_DEVICE_QA.md` (microphone, camera, clipping on real devices).
- CI effect of the parallel test step: unmeasured until something is pushed.

## Open risks
- Receipt photo uses the in-app system capture view; a custom camera surface needs pixel rotation +
  re-encode that must be verified on a device.
- CLOSED in the closure run: a receipt captured after a shopping finish is reconciled with that purchase.
- Older app builds (1 / 2) do not know the `mark_pantry_missing` intent and show an error for that phrase.
- Voice interruption hardening (`AudioInterruptionMode.none`) is reasoned from the plugin source, not
  observed on a device.
- CLOSED in the closure run: no planning path copies a recipe into the workspace any more.
- Wave A on production keeps spice amounts until the v3 batch is published.


---

## Build 3 closure run (2026-10-08, same working trees, nothing committed / pushed / deployed)

Scope: P0-1 purchase/receipt reconciliation, P0-2 global-recipe planning, P1-1 analyzer, P1-2 final gates.
HEADs unchanged (backend `57ac143`, mobile `10b2de2`). Pre-existing user files (`.idea/*`,
`android/gradle.properties`, `.serena/*`) untouched.

### P0-1 - one shopping trip, one purchase

Root cause: a shopping finish stages a `shopping_finish` purchase (stock, fulfilment, price observation,
expense). `POST /purchases/{ws}` for a receipt knew nothing about it and always created a second
purchase with its own stock, expense and observations. There was no link between the two and no
constraint that could have refused the second one.

Design (`savvy/domain/purchases/reconciliation.py`, details in `docs/build3/ARCHITECTURE.md` section 6):
- A receipt either creates a purchase or RECONCILES with an existing one. Purchase rows stay immutable;
  the receipt is appended as evidence (`purchase_receipt_reconciliations`, UNIQUE per purchase and per
  workspace + actor + idempotency key; `purchase_line_receipt_evidence`, UNIQUE per line, with the
  match basis `user | barcode | name | quantity`).
- Which purchase: explicit id from the app (the finish confirmation's "Bon scannen" carries it) ->
  explicit "Neuer Einkauf" -> otherwise automatic only with exactly one STRONG candidate (>= 2 exact line
  pairs covering >= half of the trip, <= 24 h, not reconciled, nothing unresolved). No candidate -> new
  purchase. Anything else -> 409 `reconciliation_choice_required`. Merchant, total, product family, one
  matching item or an AI guess never merge.
- Which line: exact pairs only; a receipt line with no exact partner -> 409
  `reconciliation_lines_unresolved`, the user maps it or marks it "zusätzlich gekauft" (appended to the
  SAME purchase, acquired once).
- Price: unknown -> filled once; same -> nothing; different -> old observation superseded (one ACTIVE
  observation per line, partial unique index), expense reversed with the existing ledger reversal and
  booked once; before/after amounts kept on the reconciliation row.
- Authorization: other workspace 404, other member 403. Found in the self-review and closed: a household
  trip finished by ANOTHER member is now listed as a non-selectable candidate, so that member's receipt
  is asked about instead of silently becoming a second purchase.
- App: `ReconciliationQuestion` + two dialogs (`reconciliation_dialogs.dart`), `confirmPurchaseWithReconciliation`
  (bounded rounds, same idempotency key), reconciled success text, "Bon scannen" on the finish snackbar.

Migration: `0040_build3_receipt_reconcile` <- `0039_build3_purchase_learning` (two tables,
`price_observations.superseded_at`, one-active-observation index; no back-fill; downgrade tested).
Single head `0040_build3_receipt_reconcile`.

### P0-2 - planning a global recipe never copies it

Root cause: `meals/planner.py::_select_recipes` called `recipes.service.import_starter_recipe` for every
catalog entry it wanted to plan, and that function constructed a workspace `Recipe` from the catalog
entry and committed it. It predates global recipes (POL-57 P0E), when a workspace copy was the only way
a catalog entry could be referenced by a meal. The explicit endpoint
`POST /recipes/{ws}/starter-catalog/{key}/import` shared the same function.

Design:
- `recipes.service.recipe_for_catalog_entry` is the one resolution and returns a REFERENCE: the
  workspace's pre-Build-3 copy if it has one, otherwise the global recipe (materialized once per catalog
  key by `global_catalog.global_recipe_for_entry_uncommitted`, race-safe behind a savepoint).
  `import_starter_recipe` is now a thin alias; nothing constructs a workspace `Recipe` from a catalog
  entry. Audit result: two `Recipe(...)` constructions remain in `savvy/` - the global mirror and
  `create_recipe` (user authorship).
- The weekly planner ensures the global catalog first and plans by reference. Northstar ensure / horizon /
  refresh, MealVariant persistence, need reconciliation and shopping already read through
  `scope.readable_by_id` / `offered_to` (verified, unchanged).
- `today/decision.py` (legacy "cook this now" suggestion) filtered `Recipe.workspace_id == ws`; it now
  reads the offered scope, otherwise it would have lost every catalog recipe once copies stopped.
- No migration, no back-fill, no deletion. Pre-Build-3 copies stay readable and plannable and shadow
  their global twin. Possible later cleanup (not done): unedited rows with
  `workspace_id IS NOT NULL AND source_catalog_key IS NOT NULL`.
- App: unchanged behaviour (the endpoint answers with the global recipe, which the list already
  contains); two stale comments corrected.

### P1-1 - analyzer

`lib/core/observability/analytics_events.dart`: braces added to two single-statement `if`s (the two
pre-existing `curly_braces_in_flow_control_structures` infos). No suppression, no `ignore_for_file`.

### Targeted results while implementing

- `tests/test_build3_reconciliation.py`: 37 passed (the brief's 10 cases plus line mapping, ambiguity,
  appended lines, learning, constraints, race, other-member).
- `tests/test_build3_planner_no_copy.py`: 14 passed (the brief's 10 cases plus on-demand
  materialization, race fallback, Today suggestion).
- `tests/test_migration_lifecycle.py`: new class for 0040, 2 passed; head expectation updated.
- Purchase / finance / shopping group (9 files): 224 passed.
- Recipe / planner group (11 files): 453 passed, 4 failed - the four tests that asserted the old copy
  behaviour; rewritten to the new invariant, then green (243 passed over the 5 re-run files).
- App: `build3_receipt_reconciliation_test.dart` + `purchase_draft_controller_test.dart`: 44 passed.

### Existing tests whose expectation changed on purpose (not weakened)

- `test_recipe_catalog_v2`: "import records catalog key and no duplicates" -> "returns the one global
  recipe and copies nothing" (+ a new test for a pre-Build-3 copy); the planner test now asserts global
  references and zero workspace rows.
- `test_northstar_phase1_foundation::test_import_is_still_idempotent`: one row, and it is global.
- `test_build3_food_execution` (legacy-copy shadow test) and `test_build3_purchase_learning` (S24):
  build their precondition explicitly (`legacy_catalog_copy`, `reconcile_as_new`).

### Final gates (after ALL closure edits)

- Backend full suite, final clean run `python -m pytest -q -n 2 --dist=loadgroup`: 2872 passed,
  0 failed, 1603 s.
- Before that, two runs with the recommended `-n 4 --dist=loadgroup` each ended 2871 passed / 1 failed
  (1916 s and 1584 s - the host was under heavy memory pressure, 2x slower than the 796 s benchmark).
  The single failure was a DIFFERENT old-migration lifecycle test each time and neither was an
  assertion: run 1 `psycopg.OperationalError: server closed the connection unexpectedly` while an
  Alembic subprocess upgraded 0017 -> 0018; run 2 `OSError: [WinError 10055]` (Windows out of socket
  buffer space) while connecting for an upgrade to 0030. The database container did not restart.
  `tests/test_migration_lifecycle.py` alone: 29 passed; the second test alone: 1 passed. Treated as
  host resource exhaustion, not as a regression - but it means `-n 4` is not reliable on this
  machine when memory is short; `-n 2` is.
- Alembic: one head, `0040_build3_receipt_reconcile`. Migration lifecycle and OpenAPI snapshot tests are
  part of the clean run. OpenAPI regenerated (`openapi/savvy.openapi.json`).
- `flutter test` (full): 1491 passed, 0 failed, 1200 s.
- `flutter analyze`: "No issues found!", exit 0.
- API contract gate: 116 callsites / 116 operations PASS; contract tool tests 43 passed. The two new
  request fields of the confirm call are registered in `mobile_api_contract.json`.
- `flutter build apk --debug`: built `build/app/outputs/flutter-apk/app-debug.apk` (exit 0, 241 s).
  `pubspec.lock` unchanged; build number still `1.0.0+3`.

### Remaining risks after the closure run

- CLOSED in the final integrity run: a differing receipt quantity now corrects the stock by the difference.
- Builds 1 / 2 do not know the two 409 reconciliation codes and show the message as an error; they also
  never send the purchase id, so they rely on the automatic match.
- CLOSED in the final integrity run: an expense the user deleted is never booked again by a receipt.
- Asking instead of guessing means a user can still answer "Neuer Einkauf" for a receipt that is the
  same trip - an explicit decision, not a silent duplicate.
- Pre-Build-3 workspace recipe copies remain (by design); they are not deduplicated.
- Unchanged from before: custom receipt camera not built; real-device proof of voice, camera and the new
  dialogs is open (`BUILD3_DEVICE_QA.md`, new section 5a).

---

## Build 3 final integrity closure (2026-10-08, same working trees, nothing committed / pushed / deployed)

Scope: exactly two risks left open by the closure run. HEADs unchanged (backend `57ac143`, mobile
`10b2de2`). Pre-existing user files untouched.

### A. Receipt-confirmed quantity -> Inventory

Root cause: the reconciliation stored the receipt's amount / unit on the evidence row but
`effective_line` deliberately kept the booked quantity ("a reconciliation never changes how much was
acquired") and no code touched the stock amount. Booked 500 g + receipt 1000 g left 500 g in the kitchen.

Implementation (`savvy/domain/purchases/quantity_reconciliation.py`, called once per paired line from
`reconcile_uncommitted`):
- confirmed minus booked, in `Decimal`, inside ONE dimension (the existing `recipes.units.normalize`).
- the DIFFERENCE is applied to the stock row the purchase line created, as one compensating
  `InventoryEvent` (`adjust`, new source `purchase_reconciliation`). Stock already used up and more was
  bought -> the difference is acquired (`acquire`, same source). Less was bought than is left -> zero at
  most; intended and applied delta are both stored. The original `acquire` event is never edited.
- incomparable units (g vs ml, Stk vs g, slices, opaque units) -> `unresolved`: evidence kept, stock
  untouched, reported per line (`quantity_reconciliation`), nothing converted.
- presence-only shopping row booked as a bare container ("1 Stk"), stock row untouched, receipt states
  mass / volume -> the row becomes that quantity (`established`). Decided from the fulfilled Needs
  recorded on the purchase line, never from the product name.
- price observation and the stock row's per-unit price are restated over the confirmed quantity.
- Idempotency / concurrency: evidence row UNIQUE per line (0040), reconciliation UNIQUE per purchase
  (0040), correction event UNIQUE per line (`uq_inventory_events_reconciliation_line`, 0041); the stock
  row and the purchase row are locked `FOR UPDATE`; a replay returns before any write.

### B. A deliberately deleted expense

Root cause: `DELETE /finance/{ws}/expenses/{id}` hard-deletes the expense and the FK sets
`purchase_transactions.food_expense_id` to NULL. `_reconcile_finance` read "no expense" as "never
booked" and created one for every shopping-finish purchase with a confirmed price - undoing the user's
deletion. Nothing recorded WHY the expense was absent.

Implementation (`savvy/domain/purchases/finance_link.py`):
- the deletion endpoint records `purchase_expense_removals` (purchase, removed expense id and amount,
  actor, reason `user_deleted`; UNIQUE per purchase) in the same transaction as the deletion. Nothing is
  recorded for an expense entered by hand.
- `_reconcile_finance` checks that record first and then books nothing - whatever the receipt confirms and
  even when the request opts in to Finance. The answer carries `finance_suppressed: true`.
- unknown price -> one expense; same price -> nothing; different price -> reversal + one expense;
  user-deleted -> nothing, permanently. A system replacement (price correction) is NOT a removal.
- no automatic way back; the user adds an expense themselves.
- App: the success view states it ("Nicht in Finanzen gebucht - du hattest diese Ausgabe geloescht"),
  plus one line each for corrected and unresolved quantities. No new flow, no dialog.

### Migration

`0041_build3_receipt_integrity` <- `0040_build3_receipt_reconcile`: `inventory_events` source CHECK gains
`purchase_reconciliation`; partial unique index `uq_inventory_events_reconciliation_line`; five nullable
quantity-outcome columns + CHECK on `purchase_line_receipt_evidence`; table `purchase_expense_removals`.
No back-fill (old evidence keeps `quantity_status = NULL`; no purchase is declared "removed"). Downgrade
tested; it deletes compensating events first, as 0025 does for its own compensating source. 0040 was not
edited. Single head `0041_build3_receipt_integrity`.

### Tests

- `tests/test_build3_receipt_integrity.py` (new): 24 passed - Q1-Q10 (12 tests incl. partial use,
  used-up stock, DB-level uniqueness, a real two-thread race) and F1-F10, plus the export columns.
- `tests/test_migration_lifecycle.py`: new class for 0041 (2 tests), stepping test extended, head updated.
- `tests/test_build3_reconciliation.py`: 37 passed; ONE expectation changed on purpose - the user-mapped
  line test asserted the stock stayed at the booked 450 g; it now asserts 500 g (the receipt's quantity)
  and `quantity_reconciliation = corrected`.
- Targeted group (15 files: integrity, reconciliation, purchases, price observations, receipt memory,
  finance, inventory events, shopping projection, OpenAPI snapshot): 408 passed.
- App: reconciliation + purchase controller + capture analytics tests: 53 passed.

### Final gates (after ALL edits of this run)

- Backend full suite, `python -m pytest -q -n 2 --dist=loadgroup`: 2898 passed, 0 failed, 1133 s.
- Alembic: one head `0041_build3_receipt_integrity`; migration lifecycle and OpenAPI snapshot tests are
  part of that run; OpenAPI regenerated.
- `flutter analyze`: "No issues found!", exit 0.
- `flutter test` (full): 1492 passed, 0 failed, 1117 s.
- API contract gate: 116 callsites / 116 operations PASS; contract tool tests 43 passed.
- `flutter build apk --debug`: built build/app/outputs/flutter-apk/app-debug.apk (exit 0, 276 s); pubspec.lock unchanged; build number still 1.0.0+3.

### Remaining device gates added by this run (not yet in BUILD3_DEVICE_QA.md)

- Finish a trip with "500 g Nudeln", reconcile a receipt that says 1000 g: the kitchen shows 1000 g once,
  and the confirmation says "Vorrat bei 1 Artikel an die Menge vom Bon angepasst".
- Reconcile a receipt whose unit does not match (ml booked, g on the receipt): stock unchanged, the
  confirmation asks to check the quantity.
- Delete the trip's expense in Finance, then reconcile its receipt: Finance stays empty and the
  confirmation says so.

### Remaining risks

- `unresolved` quantities need the user to correct the stock by hand in the kitchen; there is no guided
  resolution step.
- A corrected quantity does not re-open shopping demand: a Need that was fulfilled by the booked amount
  stays fulfilled even when the receipt proves less was bought (fulfilment is deliberately not re-run).
- Expense removals before migration 0041 are not recorded (nothing is back-filled); such a purchase is
  treated as "never booked". No shopping-finish purchase exists in production yet, so this only concerns
  older barcode / manual purchases reconciled explicitly.
- Suppression is permanent per purchase; there is no "book it after all" action besides adding an
  expense by hand.
- `-n 4` remains unreliable on this host under memory pressure; `-n 2` is the proven configuration here.
- Unchanged: custom receipt camera not built; builds 1 / 2 do not know the reconciliation codes;
  physical-device proof is open.
