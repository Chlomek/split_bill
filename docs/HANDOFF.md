# Split Bill: handoff for the next Claude Code session

This file was written on 2026-12-02, when the shared-groups work was merged into `main`. It is for a Claude Code session on another computer. From here the work is **fixing design issues and bugs as they come up**. Read this file first, then `FEATURES.md` and the design doc linked below.

## What the app is

Split Bill is a Flutter app with a Czech UI. Friends shop together, and one person enters each receipt. They can photograph the receipt (AI reads it), or type the expense in. The app keeps track of who owes whom, simplifies the debts, and shows a Czech QR payment code (SPAYD) for paying back.

## Design

- **The approved UI design** is the claude.ai Design canvas "Split Bill UI": https://claude.ai/artifact/ChDQwH5QcN4ZtAG5TZwpRQ. It is under the same claude.ai account. The "Návrh" page has the 8 screens. The "Záloha" page has a variant that was rejected.
- **The look:**
  - The world of a Czech pub receipt: paper background `#EEEAE0`, white slips with a perforated edge.
  - Fonts: IBM Plex Mono for amounts, Schibsted Grotesk for the UI.
  - Colours: emerald `#0B7A53` for actions and "done", amber for anything still open.
  - Its code is in `lib/core/config/theme.dart` (AppColors, AppFonts, AppTheme). The palette in `FEATURES.md` §10 is older; the canvas is what counts.
- **Decisions the user confirmed for the item-assignment screen** (`assign_items_screen.dart`):
  - Person first: pick a person in the bottom bar ("Všichni" is first), then tap the items they had. Opening each item one by one was rejected as too slow.
  - One tap = one piece. Going over an item's piece count asks first, then splits it proportionally. An item with 1 piece is split evenly between everyone who tapped it.
  - Item rows have a fixed height. "Začít znovu" resets the screen, with undo. There is no line breaking down the receipt or tip. Keep as much room for the list as possible.
- **The IBAN privacy note** appears only where the IBAN is set up, nowhere else. The IBAN never leaves the phone.
- **Debtors have no screens of their own.** They text the lender or ask in person. The lender records and confirms payments ("Ukázat QR" / "Přišly peníze?"). Don't propose "request a QR" or "I've paid" screens.
- **Text conventions:**
  - Czech, and gender-neutral where it matters, e.g. "Platil(a)", "odpojen(a)".
  - Use a non-breaking space (` `) so a number stays on the same line as its unit ("3 ks", "Pepa 2×").

## Architecture (shared groups on Supabase)

- **The server is the source of truth.** The phone keeps a copy in `LocalStore`, one JSON document in shared preferences.
- **New expenses and settlements go through an outbox** (`lib/core/sync/outbox.dart`).
  - It works offline.
  - Items are shown as "Čeká na uložení" until sent.
  - An item the server refused gets "Zkusit znovu" / "Zahodit".
- **Sign-in:** anonymous Supabase sign-in only. Email login is planned **before the paywall/launch** (a 6-digit email code linked to the existing anonymous account).
- **Database access goes only through `security definer` RPC functions** (`supabase/migrations/`). Tables have no grants; RLS select policies are there as a second line of defence.
  - Error codes: `SB403` (not allowed), `SB404` (not found), `SB409` (conflict: the expense was changed by someone else).
  - `get_my_data()` returns everything the user can see: groups, members, expenses, items, splits, settlements, events.
- **Key code:**
  - `lib/core/backend/`: `supabase_backend_api.dart` (`guard` turns errors into BackendOffline / BackendConflict / BackendRejected) and `sync_service.dart`.
  - `lib/core/sync/migration_service.dart`: uploads groups from old phone-only builds the first time the app starts.
  - `lib/features/groups/application/group_providers.dart`: `GroupDetail` and `GroupActions`.
- **Joining a group:** with an invite code or a link. The person joining can take over a placeholder member ("Jsem Pepa").
- **"Odpojit od telefonu"** puts a member back to having no phone, so they can join again from a new phone.
  - Only the group's creator can do it.
  - The creator can never be unlinked.
  - Each unlink leaves a note in the group history that every member sees (`group_events` table, `GroupEvent` model).
- **Receipt reading** runs in the Supabase Edge Function `supabase/functions/scan-receipt`, which calls Gemini.
  - The Gemini key exists only as the Supabase secret `GEMINI_API_KEY`. It is never in the app.
  - The function accepts only signed-in users, at most 6 images and 12 MB, with a 55 s timeout.
  - Offline, the app falls back to on-device ML Kit, which is weak (see open items).
- **Getting photos:**
  - The camera button opens the native document scanner. It also has a gallery shortcut: inside the scanner on Android, as a camera-or-gallery choice on iOS.
  - The group screen also has "Vybrat fotky z galerie".
  - One receipt can be read from up to 6 photos.

Full design: `docs/superpowers/specs/2026-12-02-shared-groups-supabase-design.md`. The plan it was built from: `docs/superpowers/plans/2026-12-02-shared-groups-supabase.md`.

## Rules from the user (keep them)

- **Never** put the Supabase `service_role` / secret key into `app.env` or the chat. Never print the anon/publishable key.
- The user sets secrets themselves (`supabase secrets set GEMINI_API_KEY=...`), so the Gemini key never passes through Claude.
- Don't use the Supabase MCP connector; the user doesn't want it. Use the Supabase CLI. On the original PC it is at `$env:USERPROFILE\scoop\shims\supabase.exe` (not on PATH). Hosted changes use `--remote --yes`. On another computer, check where the CLI is and that it is linked to the project (`supabase link`).
- **Commit only when the user asks.** Branch first if on `main`.
- Stay on the Gemini free tier for now. Before switching to a paid key, add a per-user daily scan limit to the Edge Function, because anyone can sign in anonymously and call it.
- Explain things in plain words. The user's Czech UI wording matters.

## How to run and check

```powershell
flutter pub get
flutter run
```

- `app.env` is not in git; copy it from the original PC. It needs `SUPABASE_URL` and `SUPABASE_ANON_KEY`. It must **not** contain `GEMINI_API_KEY`.
- Tests: `flutter test` (115 tests, all passing at handoff).
  - Widget tests use `tester.runAsync` loops instead of `pumpAndSettle`; see `test/widget/group_detail_reload_test.dart` for the pattern.
  - `test/fakes/in_memory_backend.dart` mimics the server functions. Keep its rules in step with the SQL.
- `flutter analyze` shows only info notices about the deprecated `package:flutter/material.dart` import. Errors or warnings would be new.
- Checking the real backend: `dart run tool/backend_smoke_test.dart`. It runs 13 checks against the hosted project as several anonymous users and deletes its test group afterwards.

## Open items

- **Manual check on two phones is not done yet:** join by code and by link (deep link), taking over a placeholder, offline saving, a conflicting edit, and unlinking with its history note.
- **Weak on-device receipt reading (ML Kit fallback):** `lib/features/receipt_scan/data/mlkit_receipt_scanner.dart` found only 1 item on a Tesco receipt. Names and prices come back as separate columns, and prices have suffixes like `19,90B`. A likely fix is pairing lines by their position on the photo. The user asked to be reminded.
- **Feature idea, not designed yet:** split a bill in a large group by entering only how many people share it.
- **Email login** before the paywall/launch (see Architecture).
- **Smaller issues noted in the code review and deferred:**
  - The message shown when a join conflicts (SB409).
  - Dates and time zones.
  - Whether a group exists can be guessed from SB404.
  - A broken outbox file gets overwritten.
  - A group uploaded halfway can end up duplicated.
  - The scanner's sign-in token can expire during a long scan.
  - `config.jsonc` has anonymous sign-ins set to false for local dev.
  - Discarding after an upload has already been committed.
