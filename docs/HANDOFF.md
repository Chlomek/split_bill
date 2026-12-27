# Split Bill: handoff for the next Claude Code session

This file was written on 2026-12-02 and updated on 2026-12-03 (see "Since the handoff"). It was first written when the shared-groups work was merged into `main`. It is for a Claude Code session on another computer. From here the work is **fixing design issues and bugs as they come up**. Read this file first, then `FEATURES.md` and the design doc linked below.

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
  - `lib/features/groups/application/`: `group_detail.dart` (what a group screen shows), `group_actions.dart` (every change to a group), `group_providers.dart`, `outbox_overlay.dart` (adds what is still waiting to be sent).
  - `lib/features/*/data/*_repository.dart`: read from `LocalStore`, write through the RPCs.
- **Joining a group:** with an invite code or a link. The person joining can take over a placeholder member ("Jsem Pepa").
- **"Odpojit od telefonu"** puts a member back to having no phone, so they can join again from a new phone.
  - Only the group's creator can do it.
  - The creator can never be unlinked.
  - Each unlink leaves a note in the group history that every member sees (`group_events` table, `GroupEvent` model).
- **Receipt reading** runs in the Supabase Edge Function `supabase/functions/scan-receipt`, which calls Gemini.
  - The Gemini key exists only as the Supabase secret `GEMINI_API_KEY`. It is never in the app.
  - The function accepts only signed-in users, at most 6 images and 12 MB, with a 55 s timeout.
  - Offline, the app falls back to on-device ML Kit, which is less accurate. `receipt_ocr_layout.dart` groups its words into rows by position and `receipt_text_parser.dart` reads the items, quantities, discounts and total. A total that looks misread is dropped, because the assignment screen would spread the difference over everyone.
- **Getting photos:**
  - The camera button opens the native document scanner. It also has a gallery shortcut: inside the scanner on Android, as a camera-or-gallery choice on iOS.
  - Some phones' scanners (seen on a Xiaomi) have no gallery shortcut. So the group screen's bottom bar has its own **Galerie** button, and the scan error screens have a "Vybrat fotky z galerie" link.
  - One receipt can be read from up to 6 photos.

Full design: `docs/superpowers/specs/2026-12-02-shared-groups-supabase-design.md`. The plan it was built from: `docs/superpowers/plans/2026-12-02-shared-groups-supabase.md`.

## Since the handoff (2026-12-03 session)

Work done on the second computer after the handoff above. All of it is merged into `main`.

- **Design canvas:**
  - Brought up to date with the app.
  - New artboards: Onboarding, Profile and UploadLocal.
  - New state tweaks: GroupDetail has a sync state (online / offline / unsaved). ScanStates has capturing, reading, failed, busy, quota, offline and onDevice.
  - When the app changes, update the canvas to match.
- **UI changes the user asked for:**
  - **Invite codes** are shown as `ABCD-EFGH` everywhere (`formatInviteCode` in `create_group_sheet.dart`).
  - **Group screen bottom bar:** one row. "Vyfotit účtenku" takes the left half; **Galerie** and **Ručně** take a quarter each, with the icon above the label (`_TileButton` in `group_detail_screen.dart`).
  - **"bez aplikace"** on a member row is itself the link that sends an invite. There is no separate "Pozvat" button.
  - **Assign screen rows:**
    - The item name has its own line and is never cut off.
    - The second line is the takers ("Nikdo" when there are none), then quantity × price and the discount, in grey mono.
    - Both lines shrink their font a little to fit (`_ShrinkToFit`) before they would be cut off.
    - The selected person's piece count is a black pill where the state dot is (`_MineBadge`).
    - The "klepni, kdo to měl" hint was removed.
  - **Amount rows with dotted leaders** (`LeaderRow` in `receipt_widgets.dart`) measure the amount first, so long labels shorten instead of pushing the amount off.
  - **No stretch effect** when you scroll past the end of a list (`_NoStretchScrollBehavior` in `app.dart`).
- **Android release:**
  - The app ID is `cz.splitbill.app` (it was `com.example.split_bill`), and the app is named "Split Bill" on the phone. The iOS bundle ID is still the default `com.example.splitBill`.
  - **Signing:**
    - Release builds are signed with the user's own key, configured in `android/key.properties` (not in git; see `android/key.properties.example`).
    - The keystore is `splitbill-release.jks` in the folder above the repo, also not in git.
    - The user keeps the passwords. Never ask for them, and never print the file.
    - Without `key.properties`, a release build falls back to the debug key and prints a warning.
  - `android/app/proguard-rules.pro` silences R8 errors about ML Kit's Chinese, Devanagari, Japanese and Korean text models, which the app doesn't use. Without it the release build fails.
  - The gallery permissions were removed from the manifest. Android's photo picker needs none.
  - **Launcher icon:** a receipt slip on emerald, drawn by `tool/make_icon.py` (Pillow). To change it, edit the script, run it, then run `dart run flutter_launcher_icons` (config in `pubspec.yaml`).
  - **Build:** `flutter build apk --release --split-per-abi`. Phones need `app-arm64-v8a-release.apk` (about 35 MB). Raise `version:` in `pubspec.yaml` before each build that will be installed as an update.
  - **Because of the new app ID**, Android installs it as a separate app. It has a new anonymous account, so groups made in an old build must be joined again by invite code.
- **Work habit:** don't run the test suite after every small UI tweak. Run it for logic changes and before a commit.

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
- Tests: `flutter test` (255 tests, all passing).
  - Widget tests use `tester.runAsync` loops instead of `pumpAndSettle`; see `test/widget/group_detail_reload_test.dart` for the pattern.
  - `test/fakes/in_memory_backend.dart` mimics the server functions. Keep its rules in step with the SQL.
- `flutter analyze` shows no issues. Import `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`: that one is deprecated, and go_router no longer recognises its `MaterialApp`.
- Checking the real backend: `dart run tool/backend_smoke_test.dart`. It runs 13 checks against the hosted project as several anonymous users and deletes its test group afterwards.

## Open items

- **Manual check on two phones: done and working** (as of 2026-12-04). A few friends are now testing the app in real use (release APK, `cz.splitbill.app`).
- **On-device receipt reading (rewritten 2026-12-23):** covered by made-up receipt layouts in `test/unit/receipt_text_parser_test.dart`, **not yet checked on real receipts on a phone**. When one reads badly, add its layout there as a test first. Spec in `docs/superpowers/`.
- **Feature idea, not designed yet:** split a bill in a large group by entering only how many people share it.
- **Login (built 2026-12-11, branch `design-critique-fixes`):** "Zabezpečit účet" links email+password or Google to the anonymous account (same user id, so groups stay); "Přihlásit se" on the welcome screen gets back into an existing account on a new phone (clears the local copy and outbox, then syncs). Sign-out exists for secured accounts only (wipes this phone, keeps the account). No password reset, no email confirmation yet. Spec/plan in `docs/superpowers/`. Needs `GOOGLE_WEB_CLIENT_ID` in `app.env` plus Google Cloud OAuth clients (web + Android with release and debug SHA-1) and the Google provider in Supabase; until then the Google button fails and email works. Live check: `dart run tool/auth_login_check.dart` (leaves one test user to delete in the Supabase dashboard).
- **Smaller issues noted in the code review and deferred:**
  - The message shown when a join conflicts (SB409).
  - Dates and time zones.
  - Whether a group exists can be guessed from SB404.
  - A broken outbox file gets overwritten.
  - A group uploaded halfway can end up duplicated.
  - The scanner's sign-in token can expire during a long scan.
  - `config.jsonc` has anonymous sign-ins set to false for local dev.
  - Discarding after an upload has already been committed.
