# Shared Groups on Supabase: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Groups, members, expenses and settlements live in Supabase and are shared by every member's phone. New expenses and settlements survive bad signal through an outbox. Friends join with an invite code and can take over a placeholder member. Receipt reading goes through an Edge Function, so the Gemini key leaves the app.

**Architecture:** All writes go through Postgres functions (RPC, `security definer`) that check membership. Row level security lets members only *read* their groups, so a direct table write is impossible. The phone keeps `LocalStore` as a read cache: one `get_my_data()` call replaces it on refresh, and the existing local repositories keep serving all reads. New "remote" repositories reuse those reads and send writes as RPCs. New expenses and settlements go through a persistent `Outbox` first. `groupDetailProvider` merges entries still waiting in the outbox into the view, marked as pending.

**Tech Stack:** Flutter, Riverpod 2, `supabase_flutter` 2.x, Supabase Postgres (SQL migrations through the Supabase CLI), a Supabase Edge Function in Deno/TypeScript, and `http` `MockClient` for tests.

**Spec:** `docs/superpowers/specs/2026-12-02-shared-groups-supabase-design.md`

## Global Constraints

- All ids are UUIDs generated on the phone. Every write RPC is idempotent by id.
- Money columns are `numeric(12,2)`.
- Expenses and settlements are soft-deleted (`deleted_at`, `deleted_by`). Deleting a group is a hard delete with cascade, allowed only to the member row in `groups.created_by_member_id`.
- The IBAN never leaves the phone. Nothing in this plan sends it.
- Sign-in is anonymous only. Do not add email or social login, and do not make adding it later harder: always use `auth.uid()`, never a device id.
- Not in scope: HTTPS invite links, Realtime, leaving a group, premium/RevenueCat, editing or deleting while offline.
- The UI is Czech. New text uses the existing tone. Exact strings fixed by the spec: "Čeká na uložení", "Nepodařilo se uložit", "Zkusit znovu", "Zahodit", "Někdo tenhle výdaj mezitím upravil", "Nahrát skupiny z tohoto telefonu?", "Jsem <name>", "Připojit se jako nový člen".
- `flutter analyze` reports no errors or warnings, and `flutter test` passes after every task.
- Custom SQL error codes: `SB403` not a member / not allowed, `SB404` invite code or row not found, `SB409` conflict (newer version on the server).

## Review Focus

1. **The outbox retries a save that already reached the server** (the response was lost): no duplicate, and the entry counts as saved. Covered by a test in Task 6 and the smoke test in Task 2.
2. **A friend deleted an expense, then an outbox retry of its original creation arrives:** the expense must not come back. `save_expense` with no expected version must not touch an existing id, deleted or not. Covered in Task 2.
3. **Editing with a stale copy:** the save is refused with `SB409` and the user sees "Někdo tenhle výdaj mezitím upravil". It must not be treated as offline, so it must not be queued. Covered in Task 7.
4. **A refresh while outbox entries wait:** the pending expense stays visible and is counted once, never twice, even after the server's copy arrives in the cache. Covered in Task 7.
5. **The migration is interrupted halfway (the app is killed):** running it again finishes without duplicates. The old JSON is kept under a backup key until the upload succeeds. Covered in Task 9.

---

### Task 1: Supabase project files, schema and read access

**Files:**
- Create: `supabase/config.toml` (from `supabase init`)
- Create: `supabase/migrations/20261202000001_schema.sql`
- Create: `supabase/migrations/20261202000002_rls.sql`
- Modify: `.gitignore` (add `supabase/.temp/`, `supabase/.branches/`)

**Interfaces:**
- Produces the tables, with columns exactly as listed in the spec's Database section, plus:
  - `groups.created_by_member_id uuid` (no FK, to avoid the circular insert)
  - `expense_revisions(id, expense_id, snapshot jsonb, changed_by, changed_at)`
- All tables reference the parent with `on delete cascade`. Create indexes on every `group_id` and `expense_id`, and on `group_members(user_id)`.
- Produces the function `is_member(p_group_id uuid) returns boolean` (`security definer`, `stable`, `set search_path = public`).

- [ ] **Step 1:** Run `supabase init` in the repo root. Expected: `supabase/config.toml` exists.
- [ ] **Step 2:** Write the schema migration. `profiles.id` references `auth.users(id) on delete cascade`. `group_members.user_id` references `auth.users(id) on delete set null`. `expenses.updated_at` is `not null default now()`.
- [ ] **Step 3:** Write the RLS migration. `enable row level security` on every table. Add **select-only** policies:
  - `profiles`: `id = auth.uid()`, or the profile shares a group with the caller.
  - `groups`: `is_member(id)`.
  - `group_members`, `expenses`, `settlements`: `is_member(group_id)`.
  - `expense_items`, `expense_splits`, `expense_revisions`: through the parent expense's `group_id`.

  No insert, update or delete policies.
- [ ] **Step 4:** The owner links the project (see the setup list). Run `supabase db push`. Expected: both migrations applied, no errors.
- [ ] **Step 5:** Commit: `feat(backend): Supabase schema with member-only read access`.

### Task 2: Write functions (RPC) and the backend smoke test

**Files:**
- Create: `supabase/migrations/20261202000003_functions.sql`
- Create: `tool/backend_smoke_test.dart`

**Interfaces:**
- Produces these SQL functions. All are `security definer`, `set search_path = public`, `grant execute ... to authenticated`, and `revoke ... from anon, public`. Every function first checks that `auth.uid()` is not null and that the caller is a member (where a group is involved). Otherwise it raises `SB403`.
  - `rename_me(p_display_name text) returns void`: upserts the profile and sets `display_name` on all of the caller's memberships.
  - `create_group(p_group jsonb, p_member jsonb) returns void`: inserts both rows (the member's `user_id = auth.uid()`) and sets `created_by_member_id`. If the group id already exists, it does nothing.
  - `rename_group(p_group_id uuid, p_name text) returns void`
  - `delete_group(p_group_id uuid) returns void`: only when the caller's member row equals `created_by_member_id`, otherwise `SB403`.
  - `add_virtual_member(p_member jsonb) returns void`: idempotent by id.
  - `save_expense(p_expense jsonb, p_items jsonb, p_splits jsonb, p_expected_updated_at timestamptz) returns timestamptz`: returns the stored `updated_at`.
    - With `p_expected_updated_at` null, it inserts only if the id doesn't exist, deleted or not. If it exists, it returns the existing `updated_at` and changes nothing.
    - With a value: if the row's `updated_at` (to the millisecond) differs, or the row is soft-deleted, it raises `SB409`. Otherwise it writes the old version into `expense_revisions`, updates the expense, replaces its items and splits, and sets `updated_at = now()`, `updated_by = auth.uid()`.
    - `created_by` is always `auth.uid()` on insert, and is never taken from the payload.
  - `delete_expense(p_expense_id uuid, p_expected_updated_at timestamptz) returns void`: same `SB409` check, then soft delete.
  - `add_settlement(p_settlement jsonb) returns void`: insert, or do nothing if the id exists.
  - `delete_settlement(p_settlement_id uuid) returns void`: soft delete. Idempotent.
  - `get_my_data() returns jsonb`: `{groups, members, expenses, expense_items, expense_splits, settlements}` for all of the caller's groups, without soft-deleted rows or their items and splits. Keys and row shapes match the existing `toJson()` of each model.
  - `preview_invite(p_code text) returns jsonb`: `{group_id, group_name, placeholders: [{id, display_name}]}`. Upper-cases the code and strips spaces and dashes first. Raises `SB404` if not found. Unlike the others, it doesn't require membership.
  - `join_group(p_code text, p_claim_member_id uuid) returns uuid` (the group id):
    - If the caller is already a member, it returns at once.
    - With a claim, it links that member only if `user_id is null`, otherwise `SB409`.
    - Without one, it inserts a member named from `profiles.display_name`.
  - `unlink_member(p_member_id uuid) returns void`: the caller must be a member of that group and must not be unlinking themselves. Sets `user_id = null` and `is_virtual = true`.
  - `import_local_data(p_data jsonb) returns void`: the same keys as `get_my_data`, plus `groups[].created_by_member_id`.
    - Inserts with `on conflict (id) do nothing`.
    - Before inserting a group's rows, it checks that the group either doesn't exist or already has the caller as a member, otherwise `SB403`. So it can't write into someone else's group.
    - It overwrites `created_by` with `auth.uid()`.
- Produces `tool/backend_smoke_test.dart`:
  - A plain Dart script run with `dart run tool/backend_smoke_test.dart`. It reads `SUPABASE_URL` and `SUPABASE_ANON_KEY` from `app.env`, and uses the `supabase` package through `supabase_flutter`'s dependency (`SupabaseClient` directly, no Flutter).
  - It signs in two separate anonymous clients A and B, runs the checks below, and prints `OK` or `FAIL <name>`. It exits with code 1 on any failure and deletes its test group at the end.

- [ ] **Step 1: Write the smoke test first.** Checks, each with a name:
  - `outsider_cannot_read`: B selects `groups`, `expenses` and `group_members` directly and gets 0 rows of A's group.
  - `outsider_cannot_write`: B calls `save_expense` and `add_settlement` on A's group and gets `SB403`.
  - `direct_insert_blocked`: A inserts into `expenses` directly and it fails.
  - `create_retry_no_duplicate`: `save_expense` with a null expected version, twice → `get_my_data` has exactly 1 expense.
  - `retry_cannot_resurrect`: delete the expense, then call `save_expense` with a null expected version again → the expense stays deleted.
  - `stale_edit_conflict`: edit with the right `updated_at` succeeds and adds 1 revision. Editing again with the old `updated_at` gives `SB409`.
  - `join_and_claim`: A adds placeholder "Honza". B's `preview_invite` lists Honza. B joins claiming Honza → B's `get_my_data` shows the group, and Honza's `user_id` is B. A second claim of Honza by a third client gives `SB409`.
  - `unlink_then_reclaim`: A unlinks B's member. B no longer sees the group. B joins again claiming it → B sees it again.
  - `only_creator_deletes`: B's `delete_group` gives `SB403`. A's succeeds.
- [ ] **Step 2:** Run `dart run tool/backend_smoke_test.dart`. Expected: FAIL, because the functions don't exist yet.
- [ ] **Step 3:** Write the functions migration as specified in Interfaces. Run `supabase db push`.
- [ ] **Step 4:** Run `dart run tool/backend_smoke_test.dart`. Expected: every check `OK`, exit code 0.
- [ ] **Step 5:** Commit: `feat(backend): RPC write functions with membership checks and smoke test`.

### Task 3: Audit fields on the domain models

**Files:**
- Modify: `lib/features/expenses/domain/expense.dart`, `lib/features/settlements/domain/settlement.dart`, `lib/features/groups/domain/group.dart`
- Test: `test/unit/model_json_test.dart` (create)

**Interfaces:**
- Produces:
  - `Expense`: nullable `createdBy`, `updatedBy` (String), and `DateTime? updatedAt`. JSON keys: `created_by`, `updated_by`, `updated_at`.
  - `Settlement`: `String? createdBy` (`created_by`).
  - `Group`: `String? createdByMemberId` (`created_by_member_id`).
  - All new fields are optional in constructors, so existing call sites and old local JSON keep working.

- [ ] **Step 1:** Write the tests:
  - `test('expense round-trips audit fields')`: `toJson` → `fromJson` keeps `updatedAt == DateTime.utc(2026,12,2,10)`, `createdBy == 'u1'`, `updatedBy == 'u2'`.
  - `test('old local JSON without audit fields still loads')`: `fromJson` of a map without those keys gives nulls.
  - The same pair of tests for `Settlement.createdBy` and `Group.createdByMemberId`.
- [ ] **Step 2:** Run `flutter test test/unit/model_json_test.dart`. Expected: FAIL (the getters aren't defined).
- [ ] **Step 3:** Add the fields.
- [ ] **Step 4:** Run `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: audit fields on expenses, settlements and groups`.

### Task 4: Backend API, session and sync service

**Files:**
- Create: `lib/core/backend/backend_api.dart`
- Create: `lib/core/backend/supabase_backend_api.dart`
- Create: `lib/core/backend/sync_service.dart`
- Modify: `lib/core/storage/local_store.dart` (add `replaceAll` and `lastSyncedAt`)
- Test: `test/unit/sync_service_test.dart`, plus `test/fakes/fake_backend_api.dart`

**Interfaces:**
- Produces `lib/core/backend/backend_api.dart`:
  ```dart
  class BackendOffline implements Exception {}
  class BackendConflict implements Exception {}          // SB409
  class BackendRejected implements Exception {           // SB403, SB404, anything else
    final String code; final String message;
    BackendRejected(this.code, this.message);
  }
  abstract class BackendApi {
    String? get userId;                                   // auth.uid(), null when signed out
    Future<String> ensureSignedIn();                      // anonymous sign-in if needed; returns user id
    Future<dynamic> rpc(String function, Map<String, dynamic> params);
  }
  final backendApiProvider = Provider<BackendApi>(...);   // SupabaseBackendApi
  ```
- `SupabaseBackendApi` maps errors:
  - `SocketException`, `http.ClientException`, `TimeoutException` (15 s per call), and `AuthRetryableFetchException` → `BackendOffline`
  - `PostgrestException` with code `SB409` → `BackendConflict`
  - Any other `PostgrestException` → `BackendRejected(code, message)`
- `LocalStore` gets:
  - `void replaceAll(Map<String, dynamic> snapshot)`: replaces groups, members, expenses, splits, expense items and settlements from `get_my_data` JSON and keeps `profile`.
  - `DateTime? lastSyncedAt`, saved in the JSON document.
- Produces `SyncService(BackendApi api, LocalStore store)`:
  - `Future<void> refresh()`: calls `rpc('get_my_data', {})`, then `store.replaceAll`, sets `lastSyncedAt = DateTime.now()`, and saves. Rethrows `BackendOffline`.
  - Also `syncServiceProvider`, and `syncStatusProvider`, a `StateProvider<SyncStatus>` with `enum SyncStatus { unknown, online, offline }`, updated by `refresh`.

- [ ] **Step 1:** Write `FakeBackendApi`. It records calls as `List<(String, Map)>`, returns queued responses, and can throw a queued exception.
- [ ] **Step 2:** Write the tests:
  - `refresh replaces the cache and keeps the profile`
  - `refresh while offline keeps the old cache and reports offline`: the fake throws `BackendOffline` → the store is unchanged, the status is `offline`, and the call rethrows.
  - `replaceAll drops a group that disappeared`: removed from the server, so it's removed locally.
- [ ] **Step 3:** Run them. Expected: FAIL.
- [ ] **Step 4:** Implement `BackendApi`, `SupabaseBackendApi`, `SyncService` and the `LocalStore` additions. Run `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: backend API wrapper and sync into the local cache`.

### Task 5: Remote repositories

**Files:**
- Create: `lib/features/groups/data/remote_group_repository.dart`, `lib/features/expenses/data/remote_expense_repository.dart`, `lib/features/settlements/data/remote_settlement_repository.dart`, `lib/features/auth/data/remote_profile_repository.dart`, `lib/features/groups/data/invite_repository.dart`
- Modify: the providers at the bottom of `group_repository.dart`, `expense_repository.dart`, `settlement_repository.dart` and `profile_repository.dart`, so they return the remote versions.
- Modify: `ExpenseRepository.saveExpense` and `deleteExpense`, which gain `DateTime? expectedUpdatedAt`. The local implementation ignores it.
- Test: `test/unit/remote_repositories_test.dart`

**Interfaces:**
- Consumes: `BackendApi`, `SyncService` and `LocalStore` from Task 4.
- Each remote repository **reads** by delegating to the existing `Local…Repository` over the same `LocalStore`. It **writes** by calling the matching RPC from Task 2 and then `SyncService.refresh()`. A `BackendOffline` thrown by the refresh *after* a successful write is swallowed: the write did happen.
- `RemoteProfileRepository.saveName(name)`: `ensureSignedIn()` → `rpc('rename_me')` → stores `UserProfile(id: userId, …)` in `LocalStore.profile`. IBAN methods stay as in `LocalProfileRepository`.
- `RemoteExpenseRepository.saveExpense(expense, splits, {items, expectedUpdatedAt})` sends `p_expected_updated_at: expectedUpdatedAt?.toUtc().toIso8601String()`.
- Produces `InviteRepository`:
  - `Future<InvitePreview> preview(String code)`, where `class InvitePreview { final String groupId; final String groupName; final List<GroupMember> placeholders; }`
  - `Future<String> join(String code, {String? claimMemberId})`, which returns the group id and refreshes
  - `Future<void> unlink(String memberId)`
  - Provider: `inviteRepositoryProvider`.

- [ ] **Step 1:** Write the tests with `FakeBackendApi`:
  - `saveExpense sends one save_expense call with items and splits`: assert the function name and that `p_items` has the right length.
  - `editing passes the expected version`: `p_expected_updated_at` equals the ISO string of the given time.
  - `a conflict surfaces as BackendConflict and nothing is refreshed`
  - `offline during the refresh after a successful write is not an error`
  - `join returns the group id and refreshes`
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement the repositories and switch the providers.
- [ ] **Step 4:** Run `flutter test`. Expected: all pass. `local_repository_test.dart` still tests the local versions directly. Fix `core_flow_test.dart` by overriding `backendApiProvider` with a fake that answers `get_my_data` from what was written. Add `FakeBackendApi.inMemory()` for that.
- [ ] **Step 5:** Commit: `feat: repositories write through Supabase RPC and read from the cache`.

### Task 6: Outbox for new expenses and settlements

**Files:**
- Create: `lib/core/sync/outbox.dart`
- Test: `test/unit/outbox_test.dart`

**Interfaces:**
- Produces:
  ```dart
  enum OutboxKind { expense, settlement }
  enum OutboxState { waiting, failed }
  class OutboxEntry {
    final String id;               // = expense.id or settlement.id
    final String groupId;
    final OutboxKind kind;
    final Map<String, dynamic> payload; // expense: {expense, items, splits}; settlement: {settlement}
    final OutboxState state;
    final String? error;           // Czech message for failed entries
  }
  class Outbox {
    Outbox(SharedPreferences prefs, BackendApi api, {Duration Function(int attempt)? backoff});
    List<OutboxEntry> get entries;
    Stream<List<OutboxEntry>> get changes;
    Future<void> add(OutboxEntry entry);       // persists, then calls flush()
    Future<void> flush();                      // sends waiting entries in order; one flush at a time
    Future<void> retry(String id);             // failed -> waiting, then flush
    Future<void> discard(String id);
  }
  final outboxProvider = Provider<Outbox>(...);
  ```
- Entries are stored under the prefs key `split_bill_outbox`, as JSON.
- Sending uses `save_expense` with a null expected version, or `add_settlement`. On success the entry is removed.
  - `BackendOffline`: stop the flush, keep the entry waiting, and schedule the next flush after `backoff(attempt)`. Default: 5 s, 15 s, 60 s, then every 60 s.
  - `BackendRejected`: mark the entry `failed` with the error "Nepodařilo se uložit", then continue with the next entry.
  - After a flush that sent at least one entry, call `SyncService.refresh()`.

- [ ] **Step 1:** Write the tests:
  - `entries survive a restart`: add, then build a new `Outbox` over the same prefs → the entry is there.
  - `offline keeps the entry waiting and stops`: 2 entries, the first throws `BackendOffline` → both still waiting, and only 1 call was made.
  - `success removes the entry`
  - `a rejection marks failed and the next entry is still sent`
  - `retrying after a lost response does not duplicate`: the fake records `save_expense` twice for the same id with a null expected version, and the outbox ends empty. The server-side guarantee itself is in Task 2.
  - `discard removes a failed entry`
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement `Outbox`.
- [ ] **Step 4:** Run `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: persistent outbox for expenses and settlements made offline`.

### Task 7: Wire the app (actions, pending entries, offline and conflict messages, refresh)

**Files:**
- Modify: `lib/features/groups/application/group_providers.dart`
- Modify: `lib/app.dart` (lifecycle refresh and outbox flush)
- Modify: `lib/features/groups/presentation/group_detail_screen.dart`, `lib/features/groups/presentation/groups_screen.dart`, `lib/features/expenses/presentation/expense_detail_screen.dart`, `lib/features/receipt_scan/presentation/assign_items_screen.dart`, `lib/features/expenses/presentation/add_expense_sheet.dart`
- Create: `lib/core/ui/backend_messages.dart`
- Test: `test/unit/group_actions_test.dart`

**Interfaces:**
- Consumes: `Outbox` (Task 6), the repositories (Task 5), `SyncService` and `syncStatusProvider` (Task 4).
- `GroupDetail` gains:
  - `Set<String> pendingIds` and `Map<String, String> failedIds` (id → message)
  - `bool get offline` and `DateTime? get lastSyncedAt`
- `groupDetailProvider` watches an `outboxEntriesProvider` (a `StreamProvider` over `Outbox.changes`). It merges outbox entries of the group whose id is **not** already in the cache, so each expense is counted once. Their expenses, items, splits and settlements are included in balances.
- `GroupActions.addExpense` gains `DateTime? expectedUpdatedAt`:
  - With `expenseId == null` (new): build the objects as today, then `outbox.add(...)`. It never throws for offline.
  - With an `expenseId` (edit): call the repository with `expectedUpdatedAt`.
- `GroupActions.addSettlement` goes through the outbox.
- Every other action calls the repository directly.
- Produces `lib/core/ui/backend_messages.dart`:
  - `String backendErrorMessage(Object error)`
    - `BackendOffline` → "Bez připojení k internetu. Zkus to znovu, až budeš online."
    - `BackendConflict` → "Někdo tenhle výdaj mezitím upravil"
    - `BackendRejected` → "Nepodařilo se uložit"
  - `Future<void> runOnline(BuildContext context, Future<void> Function() action)`: shows that message in the existing snackbar style on error.
- Screens:
  - The group history shows "Čeká na uložení" on pending entries. Failed entries show "Nepodařilo se uložit" with **Zkusit znovu** and **Zahodit** (`Outbox.retry` / `discard`).
  - The group list and detail show "Offline · aktualizováno <HH:mm>" while `syncStatus == offline`.
  - Both have `RefreshIndicator` calling `SyncService.refresh()`. Opening a group refreshes too.
  - The expense detail shows "Přidal(a) <name>" and, when `updatedBy` is set, "Upravil(a) <name>". Names come from the group's members by `userId`.
  - Edit and delete pass `expense.updatedAt` as the expected version.
- `app.dart`: on `AppLifecycleState.resumed` and on start, call `outbox.flush()`, then `syncService.refresh()`, ignoring `BackendOffline`.

- [ ] **Step 1:** Write the tests with `FakeBackendApi` and a `ProviderContainer`:
  - `a new expense made offline is pending and counted in balances`: the fake throws `BackendOffline` → `groupDetail.pendingIds` contains the id, and the payer's balance includes it.
  - `after the save the expense is counted once`: flush succeeds and the refresh returns it from the server → `pendingIds` is empty, the expense appears once, and the balance is unchanged.
  - `a stale edit throws BackendConflict and is not queued`: the outbox stays empty.
  - `backendErrorMessage maps each exception to its exact Czech text`
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement the provider and action changes, then the screen changes.
- [ ] **Step 4:** Run `flutter test` and `flutter analyze`. Expected: all pass, no errors or warnings.
- [ ] **Step 5:** Commit: `feat: shared groups in the app with pending saves and conflict messages`.

### Task 8: Joining, claiming a placeholder, unlinking, and deep links

**Files:**
- Create: `lib/features/groups/presentation/join_group_screen.dart`
- Modify: `lib/features/groups/presentation/groups_screen.dart` (the join sheet gets a code field instead of the info text)
- Modify: `lib/core/routing/app_router.dart` (`invite/:code` opens `JoinGroupScreen(code: code)`)
- Modify: `lib/features/groups/presentation/group_detail_screen.dart` (member menu: "Odpojit od telefonu", for members with a `userId` other than me)
- Modify: `android/app/src/main/AndroidManifest.xml` and `ios/Runner/Info.plist` (register the `splitbill` scheme)
- Test: `test/widget/join_group_test.dart`

**Interfaces:**
- Consumes: `InviteRepository` (Task 5) and `runOnline` (Task 7).
- `JoinGroupScreen(code)`:
  - Calls `preview` and shows the group name.
  - Shows one button "Jsem <name>" per placeholder, plus "Připojit se jako nový člen".
  - On tap: `join`, then `context.go(RouteNames.groupDetail(groupId))`.
  - If the code is unknown (`BackendRejected` with code `SB404`), it shows "Pozvánka neplatí. Zkontroluj kód." with a back button.
- The code field accepts the format `ABCD-EFGH` too, and strips spaces and dashes before calling.
- Android: an `intent-filter` with `VIEW`, `DEFAULT` and `BROWSABLE`, `android:scheme="splitbill"` and `android:host="invite"`. iOS: `CFBundleURLTypes` with the scheme `splitbill`.

- [ ] **Step 1:** Write the widget tests with an overridden `inviteRepositoryProvider` fake:
  - `shows placeholders and claims the tapped one`: tap "Jsem Honza" → the fake got `claimMemberId == 'm-honza'`.
  - `joins as new member`
  - `unknown code shows the invalid message`
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement the screen, the sheet, the route, the unlink menu item and the platform scheme registration.
- [ ] **Step 4:** Run `flutter test`. Expected: all pass. Then run `adb shell am start -a android.intent.action.VIEW -d "splitbill://invite/ABCDEFGH"` on a device or emulator with the app installed. Expected: the join screen opens.
- [ ] **Step 5:** Commit: `feat: join a group by code or link and take over a placeholder`.

### Task 9: First launch: sign-in and upload of local groups

**Files:**
- Create: `lib/core/sync/migration_service.dart`
- Create: `lib/features/auth/presentation/upload_local_screen.dart`
- Modify: `lib/features/auth/presentation/onboarding_view.dart` (without a connection, show "Pro první spuštění potřebuješ internet." and keep the name)
- Modify: `lib/core/routing/app_router.dart` (redirect to `/upload-local` while `MigrationService.needsDecision` is true)
- Test: `test/unit/migration_service_test.dart`

**Interfaces:**
- Consumes: `BackendApi`, `LocalStore`, `SyncService` and `SharedPreferences`.
- Produces `MigrationService`:
  - `bool get needsDecision`: the store has groups and the prefs flag `migration_v1_done` isn't set.
  - `Future<void> upload()`:
    1. Copy the raw JSON to the prefs key `split_bill_data_backup_v1`, if it's not there yet.
    2. `ensureSignedIn()`.
    3. Rewrite the old `profile.id` to the user id in every `member.userId` and `group.createdBy`.
    4. Set each group's `createdByMemberId` to the member whose `userId` was the old profile id.
    5. `rpc('rename_me')`, then `rpc('import_local_data')` with the `get_my_data` shape.
    6. Set the flag, then `refresh()`.
  - `Future<void> discard()`: `ensureSignedIn()`, `rename_me`, clear the local groups, set the flag, refresh.
- `UploadLocalScreen`:
  - Title "Nahrát skupiny z tohoto telefonu?", a short explanation, and the buttons "Nahrát" and "Zahodit a začít znovu". "Zahodit" asks for confirmation first.
  - A progress state while working. On `BackendOffline`, show the offline message and stay on the screen.

- [ ] **Step 1:** Write the tests:
  - `upload rewrites the old profile id everywhere`: the `import_local_data` payload has no old id left, and `created_by_member_id` is set.
  - `an interrupted upload can run again`: the first `import_local_data` throws `BackendOffline` → the flag is not set and the backup exists. The second run succeeds and sets the flag. The payload is identical both times, with the same ids.
  - `needsDecision is false when there are no local groups`
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement the service, the screen, the onboarding change and the redirect.
- [ ] **Step 4:** Run `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: upload groups saved on the phone on first launch`.

### Task 10: Receipt reading through the scan-receipt Edge Function

**Files:**
- Create: `supabase/functions/scan-receipt/index.ts`
- Create: `supabase/functions/scan-receipt/prompt.ts` (the prompt text, moved verbatim from `gemini_receipt_scanner.dart`)
- Modify: `lib/features/receipt_scan/data/gemini_receipt_scanner.dart`
- Modify: `lib/core/config/env.dart` (remove `geminiApiKey`, `geminiModel` and `geminiFallbackModel`), `.env.example` (remove the GEMINI lines), and `app.env` (the owner removes `GEMINI_API_KEY`)
- Modify: `test/unit/gemini_retry_test.dart`, `gemini_receipt_scanner_test.dart`, `gemini_discount_parsing_test.dart`

**Interfaces:**
- The Edge Function `scan-receipt` (JWT verification on, the default):
  - Request body `{ "model": "lite" | "fallback", "images": [base64 jpeg, ...] }`.
  - It maps `lite` and `fallback` to the secrets `GEMINI_MODEL` (default `gemini-flash-lite-latest`) and `GEMINI_FALLBACK_MODEL` (default `gemini-flash-latest`).
  - It rejects more than 6 images or bodies over 12 MB with 400.
  - It builds the same Gemini payload as today, with the prompt, `response_mime_type` and temperature 0.1, and calls Gemini with the `GEMINI_API_KEY` secret in the `x-goog-api-key` header.
  - It returns Gemini's status code and body unchanged, so the phone's retry and reason logic keeps working. On a 55 s timeout it returns 504.
- `GeminiReceiptScanner`:
  - Constructor: replace `apiKey` with `String Function()? accessToken` and `Uri? endpoint`. Defaults: the current Supabase session's access token, and `${SUPABASE_URL}/functions/v1/scan-receipt`.
  - Default `models`: `['lite', 'fallback', 'lite', 'fallback']`.
  - It sends `Authorization: Bearer <token>` and `apikey: <anon key>`.
  - No token → `AiFallbackReason.noKey`.
  - Compression, ML Kit fallback, response parsing and the retry statuses are unchanged.

- [ ] **Step 1:** Update the tests:
  - The `MockClient` in `gemini_retry_test.dart` asserts that the request goes to the given endpoint, has the `Authorization` header, has no `x-goog-api-key`, and that the body has `model` and `images` (and no `contents`).
  - The multi-photo test asserts `images` has 3 entries.
  - The other two test files get the new constructor.
- [ ] **Step 2:** Run `flutter test`. Expected: the scanner tests FAIL.
- [ ] **Step 3:** Implement the Dart changes. Run `flutter test`. Expected: all pass.
- [ ] **Step 4:** Write the Edge Function. Then run `supabase secrets set GEMINI_API_KEY=...` (the owner runs this) and `supabase functions deploy scan-receipt`. Then rerun the earlier 4-photo check against the deployed function: post the 4 test photos with a signed-in token. Expected: HTTP 200 and 86 items. Also, `grep -rn GEMINI_API_KEY lib` finds nothing.
- [ ] **Step 5:** Commit: `feat: read receipts through a Supabase Edge Function so the Gemini key stays on the server`.

### Task 11: Two-device check

**Files:** none (manual). Findings are fixed in their own commits.

- [ ] **Step 1:** Build a release-mode APK onto a phone and the app onto an emulator. On the phone, with the existing local groups: choose "Nahrát". Expected: all groups and balances look as before.
- [ ] **Step 2:** On the emulator: onboard, enter the code of a phone group, and choose "Jsem <placeholder>". Expected: the same expenses and the same balances as on the phone.
- [ ] **Step 3:** On the phone, turn on airplane mode, scan or enter an expense. Expected: "Čeká na uložení" and an updated balance. Turn airplane mode off. Expected: the badge disappears, and the emulator shows the expense after a pull-to-refresh.
- [ ] **Step 4:** Edit the same expense on both devices, one after the other, without refreshing the second. Expected: the second device gets "Někdo tenhle výdaj mezitím upravil".
- [ ] **Step 5:** Record a settlement on the emulator. Expected: the debts on both devices agree to the haléř.
