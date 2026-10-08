# POLAWARE Build 3 - device QA (physical iPhone / TestFlight)

Everything in Build 3 that automated tests on this machine cannot prove. Nothing below has
been executed on a physical device. Tick each line on a real iPhone; note the iOS version and
model.

Preconditions: the backend with migrations `0037`-`0039` is deployed, the app build number is 3,
you are logged in with a workspace that has a confirmed nutrition baseline.

## 1. Voice - REAL MICROPHONE PROOF (manual gate)

Fresh install (or Settings > POLAWARE > Microphone reset), then:

- [ ] Hold the mic ~2 s. The iOS microphone alert appears. Tap "Erlauben".
      Expected: the message "Mikrofon ist jetzt erlaubt. Halte es noch einmal gedrückt und
      sprich." Nothing is recorded, nothing is stuck.
- [ ] Hold again, say "Ich brauche Pfeffer", release.
      Expected: "Pfeffer steht auf dem Einkauf", an Undo X, and Pfeffer as "1 Packung" on the
      Shopping card - without a confirmation step.
- [ ] Say "Pfeffer ist leer". Expected: "Pfeffer ist leer – steht auf dem Einkauf", no Undo.
- [ ] Say "Zwei Liter Hafermilch auf die Einkaufsliste". Expected: applied directly, with Undo.
- [ ] Say "Ich brauche Milch". Expected: a question for the amount, nothing written.
- [ ] While recording, pull down Notification Center a little and let go.
      Expected: the recording is not silently lost; releasing the mic still submits, or the
      take ends cleanly with a message.
- [ ] While recording, press the Home indicator / switch app. Expected: recording aborted,
      nothing submitted, mic usable afterwards.
- [ ] Background the app for 2+ minutes, return, record again. Expected: works on the first try
      (this is the "paused after interruption" case).
- [ ] During a phone call, hold the mic. Expected: "Das Mikrofon ist gerade belegt ..." - not a
      crash, not a hang.
- [ ] Deny the microphone in iOS Settings, hold the mic. Expected: the explanation plus
      "Einstellungen öffnen", which opens the app's settings page.
- [ ] Airplane mode, record. Expected: "Keine Verbindung ..." and nothing changed.

If voice says "Die Spracherkennung ist auf dem Server gerade nicht eingerichtet": this is the
backend, not the phone. Look for `ai_transcription_failed` in the backend log; `http_status`
and `error_code` name the cause (for example `ai_model_unavailable` = the API key's project has
no access to the speech-to-text model).

## 2. "Dein Essen" - title and fullscreen

- [ ] The title "Dein Essen" is white and the same size as "Einkauf" and "Finanzen".
- [ ] Open fullscreen. No text is cut off on the left - check the recipe name, the facts row,
      every ingredient and every instruction step.
- [ ] Repeat with iOS text size at the largest non-accessibility setting and at one
      accessibility size.
- [ ] Repeat on the smallest and the largest iPhone available.

## 3. Date selector (today + 5 days)

- [ ] Six pills under the header: "Heute" and five more days.
- [ ] Tap a future day. Expected: that day's meal with "Vorschau · <day>", no Done button.
- [ ] On a future day tap "Neu vorschlagen". Expected: a different meal; after reopening the
      app the replacement is still there.
- [ ] Shopping shows the demand of the future meals; after the replacement it changes.
- [ ] Tap a pill while on Einkauf or Finanzen. Expected: the Food card comes to the front.
- [ ] Around midnight (or with the device clock changed): "Heute" follows the server's day.

## 4. Meal card truth

- [ ] A spice is listed by name only (needs a recipe with `ingredient_kind = spice`, i.e. the
      Wave A contract-v2 batch published, or a new batch).
- [ ] With a confirmed package size for an ingredient authored `whole_package`: the list shows
      the package amount plus "1 × 500 g · Bedarf 450 g".
- [ ] Meal Prep on: the cooking day shows "Meal Prep · N Mahlzeiten" and batch totals; the
      following days show "Schon vorbereitet"; marking a portion done does not reduce stock.

## 5. Shopping and Finance

- [ ] No red "Heute" anywhere on the Shopping card; urgency is an icon.
- [ ] Rows read "1 × 500 g" / "1 Packung"; no "449,6 g", no "0,5 ml".
- [ ] Tick a row, tap "Preis", enter what you paid, finish.
      Expected: "... in Finanzen gebucht", and the Finance card shows the amount at once.
- [ ] Tick a row and finish WITHOUT a price. Expected: stock updated, Finance unchanged.
- [ ] Double-tap "Einkauf abschließen". Expected: one purchase, one expense.

### 5a. Receipt for a trip that is already finished (closure - one trip, one purchase)

- [ ] Finish a trip, then tap "Bon scannen" in the confirmation bar (it stays for 8 s) and
      photograph the receipt. Confirm the review. Expected: "Mit deinem Einkauf abgeglichen" /
      "Nichts doppelt gebucht"; the kitchen shows each item ONCE; Finance shows ONE expense.
- [ ] Same, but the receipt price differs from what you typed at the shelf. Expected: Finance
      shows the receipt amount once (not both, not the sum).
- [ ] Finish a trip, let the bar disappear, then capture the receipt from the right control.
      Expected: either it is matched silently (clear match) or the question "Gehört dieser Bon
      zu einem Einkauf?" lists the trip with its time and items plus "Neuer Einkauf".
- [ ] In that question choose "Neuer Einkauf". Expected: a separate purchase (items added).
- [ ] A receipt line that is named differently from your list row. Expected: "Was davon stand
      auf deiner Liste?" - the confirm button stays disabled until every line is answered;
      "zusätzlich gekauft" adds that one item, the others are not duplicated.
- [ ] Close either question with "Abbrechen". Expected: nothing is booked; the review is still
      there.
- [ ] Capture a receipt on a day without any finished trip. Expected: no question at all.
- [ ] Two accounts in one household: account A finishes a HOUSEHOLD trip, account B captures
      that receipt. Expected: B is asked; A's trip is listed greyed out ("Von einem anderen
      Haushaltsmitglied abgeschlossen ..."); B can only cancel or choose "Neuer Einkauf".

## 6. Capture controls

- [ ] Left control: ONE tap opens the POLAWARE scanner (no menu). Torch button works; close
      works; scanning a product leads to the review.
- [ ] Scan, then immediately background and reopen the app. Expected: camera resumes, no crash.
- [ ] Deny camera access. Expected: the explanation screen, not a crash.
- [ ] Right control: ONE tap opens the camera for the receipt (no source menu). Take a photo.
      Expected: "Kassenbon wird erkannt …", then the review.
- [ ] Cancel the camera. Expected: the capture screen with "Aus Galerie wählen", "Barcode
      scannen", "Manuell erfassen".
- [ ] Receipt review: a line other users mapped shows "Vorschlag: von anderen bestätigt"; a
      conflicted line shows the candidates as chips and applies none by itself.

Note: the receipt photo still uses the system capture view inside the app (bounded, upright
re-encode). A fully custom POLAWARE camera surface for receipts was NOT built in Build 3 - see
the final report.

## 7. Recipes

- [ ] Wave A recipes are listed with "POLAWARE Rezept" without importing anything.
- [ ] Plan a week (or let the next five days be planned) on a fresh account. Expected: the
      recipe list still shows each POLAWARE recipe once, marked "POLAWARE Rezept" - no second,
      unmarked entry of the same dish appears.
- [ ] "Für mich anpassen" on one, change an amount, save. Expected: "Deine Version".
- [ ] Log out and in again (or reinstall). Expected: your version is still there.
- [ ] "Original wiederherstellen". Expected: "POLAWARE Rezept" again.
- [ ] A second account does not see your version.

## 8. Operator export (desktop, operator account)

- [ ] `GET /operator/beta-export.xlsx` with a non-operator token: 403.
- [ ] With an operator token: a workbook that opens in Excel; no e-mail address, no name,
      no raw user id in any sheet.
