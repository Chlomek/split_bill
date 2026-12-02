# Shared groups on Supabase: design

Date: 2026-12-02. Status: draft, waiting for approval. Decisions marked
*(Builder-check call)* were made by Claude after a reviewer read the first
draft; the owner should check them.

## Intent

The owner shops with the same few friends almost every day. They take turns
paying, and each receipt usually has items for several people, because
"per customer" sale limits make them split purchases. Over days and weeks the
debts pile up and nobody knows the exact sum.

The app already does the per-item splitting and the debt simplification, but
everything lives on one phone. This project moves the data to Supabase, so
every friend with the app sees the same group, the same expenses and the same
running balance. Whoever has a receipt enters it on their own phone.

**Success:** after weeks of daily receipts entered from several phones, every
phone shows the same total. That total matches what really happened, so the
group can settle up with the existing debt simplification and QR payment.

## Goals

- Groups, members, expenses (with receipt lines and splits) and settlements
  are stored in Supabase and shared by every member of the group.
- Friends join with the invite code or a `splitbill://invite/<code>` link.
  When joining, they can take over an existing placeholder member ("Honza")
  together with all of its history.
- A receipt entered with no signal (in the store) is kept on the phone, shown
  as not yet saved, and saved automatically once the phone is online again.
- Every expense and settlement records who created it and who last changed
  or deleted it, so a wrong number can be traced.
- Groups that already exist on the owner's phone are uploaded on first launch
  of the new version. Nothing is lost.
- The Gemini API key leaves the app. Receipt reading goes through a Supabase
  Edge Function that holds the key.

## Non-goals (for this project)

- Editing or deleting an existing expense or settlement while offline.
  Creating a new one offline is supported; everything else needs a connection
  and says so.
- Email or social login, or use on several devices at once. Recovery after a
  lost phone works through the placeholder takeover described below. The
  owner decided to add an optional login later, before the paywall and the
  public launch. The likely shape is an email code that links to the
  existing anonymous account, so no data has to move. Nothing here should
  make that harder.
- HTTPS invite links (`https://splitbill.app/invite/...`). Those need a domain
  the owner controls. The share text keeps the code and the custom-scheme
  link.
- Premium, RevenueCat and scan quotas.
- Leaving a group, or removing a member who has expenses.
- Storing the IBAN on the server. It stays on the owner's phone, and the QR
  code is still shown on the phone of the person being paid.

## Anti-goals (a failure even if it "works")

- An expense saved twice, or lost without anyone being told.
- A save whose state is unclear: every expense is either saved, visibly
  waiting, or visibly failed with retry and discard options.
- Anyone who is not a member of a group being able to read or change it.
- Days of setup work for the owner before the app is usable.

## Constraints

- Supabase free tier. The project already depends on `supabase_flutter` and
  reads `SUPABASE_URL` / `SUPABASE_ANON_KEY` from `app.env`.
- Gemini stays on the free tier for now. Its quota is now shared by all users
  of the one server key, which is fine for a group of friends.
- The UI is in Czech; new text follows the existing tone.
- Screens talk only to the repository interfaces (`GroupRepository`,
  `ExpenseRepository`, `SettlementRepository`, `ProfileRepository`) and
  `groupDetailProvider`. Keep that boundary, and change interfaces only where
  the new behaviour needs it.
- Existing tests keep passing (`flutter test`, `flutter analyze` clean).

## Approaches considered

**A. Server as the source of truth, local cache, and an outbox for unsaved
changes. Chosen.** The app reads from Supabase and caches the last copy on the
phone for fast opening and offline viewing. New expenses and settlements go
through a persistent outbox and are retried until saved. Edits and deletes of
existing records need a connection. This was picked because it keeps the
running total trustworthy, covers bad signal in the store, and is about 1–2
days of work.

**B. Offline-first, two-way background sync.** All edits work offline and are
merged later. Rejected: merging deletes and edits from several phones is
where silent errors in a running total come from, and it is several times
the work.

**C. Online only.** Rejected: receipts are scanned in the store, where signal
is often bad, so they would have to be entered again later.

Other backends (Firebase and so on) were not considered seriously. The code
and spec are already built around Supabase.

## Design

### Identity

- On first launch after onboarding (the user has entered their name), the
  app signs in to Supabase **anonymously**. The `supabase_flutter` session
  survives app restarts.
- The first launch needs a connection. Without one, onboarding says so and
  waits. That doesn't hurt the in-store case: joining a group needs a
  connection anyway, so a brand-new user has no group to add receipts to
  until they've been online once. *(Builder-check call.)*
- A `profiles` row (`id = auth.uid()`, `display_name`) holds the name.
  `UserProfile.id` becomes the Supabase user id.
- Renaming yourself updates `profiles.display_name` and the `display_name` of
  your memberships, as `renameUserMembers` does today.

### Database

All ids are UUIDs **generated on the phone**. Every write is an upsert by id,
so retrying a write that already reached the server cannot create a
duplicate. Money is `numeric(12,2)`.

| Table | Columns (besides `id`) |
|---|---|
| `profiles` | `display_name`, `created_at` |
| `groups` | `name`, `type`, `invite_code` (unique), `created_by`, `created_at` |
| `group_members` | `group_id`, `user_id` (nullable), `display_name`, `is_virtual`, `created_at` |
| `expenses` | `group_id`, `paid_by_member_id`, `total_amount`, `title`, `source`, `created_at`, `created_by`, `updated_at`, `updated_by`, `deleted_at`, `deleted_by` |
| `expense_items` | `expense_id`, `name`, `quantity`, `line_total`, `discount`, `everyone`, `rest_to_everyone`, `pieces` (jsonb, member id → count) |
| `expense_splits` | `expense_id`, `member_id`, `amount_owed` |
| `settlements` | `group_id`, `from_member_id`, `to_member_id`, `amount`, `created_at`, `created_by`, `deleted_at`, `deleted_by` |

Columns mirror the existing `toJson()` of each domain model. New audit fields
are added to the models.

`expense_revisions` (`expense_id`, `snapshot` jsonb of the expense with its
items and splits, `changed_by`, `changed_at`) keeps the previous version
every time `save_expense` overwrites an existing expense, so an edited
amount can be traced and restored. *(Builder-check call.)*

**Deleting** an expense or settlement is a soft delete (`deleted_at`,
`deleted_by`). Deleted records drop out of balances and lists. They are kept
so an accidental delete by a friend can be traced, and undone in the database
if needed. Deleting a whole group is a hard delete with cascade, allowed only
to the creator's **member row** (`groups.created_by_member_id`), not to a
user id. That way a creator who recovers on a new phone by claiming their old
membership can still delete the group. *(Builder-check call.)*

### Access rules (row level security)

- A helper `is_member(group_id)` checks for a `group_members` row with
  `user_id = auth.uid()`.
- Members can read everything in their groups. They can add, edit and
  soft-delete any expense or settlement, add placeholder members, and rename
  the group. These are friends, so everyone is trusted equally, and the audit
  fields show who did what.
- Anyone signed in can create a group. The creator is added as its first
  member in the same transaction.
- Non-members cannot read anything, except through the two invite functions
  below.

### Server functions (Postgres RPC)

- `save_expense(expense, items, splits)`: in one transaction, upserts the
  expense, replaces its items and splits, and sets `updated_at` /
  `updated_by`. Idempotent, so retries are safe. Editing an existing
  expense passes the `updated_at` the phone last saw. If the server's copy
  is newer (a friend changed it meanwhile), the save is refused, and the app
  says "Někdo tenhle výdaj mezitím upravil", then reloads it. The
  soft-delete of an expense or settlement does the same check. A brand-new
  expense from the outbox is inserted only if its id doesn't exist yet. If
  it does, the retry counts as already saved, so an outbox retry can never
  bring back an expense a friend has since deleted. *(Builder-check call.)* This is the only way the
  app writes expenses, so a half-saved receipt cannot exist.
- `preview_invite(code)`: returns the group name and its unclaimed
  placeholder members (id and name only), so the joining screen can ask
  "Jsi to ty?". Runs with elevated rights and exposes nothing else.
- `join_group(code, claim_member_id)`: adds the caller to the group. With a
  `claim_member_id`, it links that placeholder to the caller
  (`user_id = auth.uid()`, `is_virtual = false`), and all of its history comes
  with it. Without one, it creates a new member. Joining twice is harmless.
- `unlink_member(member_id)`: a member turns another member back into a
  placeholder (`user_id = null`, `is_virtual = true`). This is how someone
  with a new or reset phone gets back in: a friend unlinks their old
  membership, and they rejoin with the code and claim it.
- `import_local_data(...)`: the one-time upload described under Migration.

### App side

- **Remote repositories** implement the existing interfaces on top of
  Supabase. The local repositories stay for tests.
- **Cache:** after each successful fetch, the group's data is stored on the
  phone, reusing `LocalStore`'s JSON format. The group list and detail open
  from the cache at once, then refresh from the server. With no signal, the
  cached copy is shown with a quiet "offline, last updated …" note.
- **Refreshing:** on opening a group, pull-to-refresh, and when the app comes
  back to the foreground. Live updates through Supabase Realtime are a
  welcome extra on the group detail screen, if they turn out simple; they
  are not required.
- **Outbox:** creating an expense or a settlement first writes the operation
  into a persistent outbox (shared preferences), then tries to send it. The
  outbox is flushed in order on app start, on returning to the foreground,
  after each new entry, and on a short backoff timer while items are
  waiting.
  - Waiting entries show in the group's history with a "Čeká na uložení"
    badge, and they **are** counted in that phone's balances.
  - A network failure keeps the entry waiting.
  - A rejection by the server (for example, a lost membership) marks it as
    "Nepodařilo se uložit", with **Zkusit znovu** and **Zahodit**. Nothing
    is dropped silently.
- **Online-only actions** (creating a group, joining, adding a placeholder,
  editing or deleting existing records, renaming) show a clear Czech message
  when there is no connection, and change nothing.
- **Joining:** the "Připojit se" sheet gets a code field. The `invite/:code`
  route opens the same flow: preview, then either "Jsem <placeholder>" or
  "Připojit se jako nový člen", then the group opens. Android and iOS must
  register the `splitbill://` scheme, if they don't already.
- **Who did it:** the expense detail screen shows who added the expense and
  who last changed it.

### Migration of existing local data

On the first launch of this version, if the phone has local groups, the app
first asks: "Nahrát skupiny z tohoto telefonu?". The options are to upload
them, or to discard them and start with shared groups only. This is in case
a friend kept their own copy of the same group, which would otherwise create
a duplicate with overlapping debts. *(Builder-check call.)* On upload:
1. Sign in anonymously.
2. Rewrite the old local profile id to the new Supabase user id in members
   and `created_by`.
3. Upload everything through `import_local_data`. It uses the existing ids,
   so it is idempotent, and an interrupted upload can simply be run again.
4. Mark the migration as done, and keep the old JSON until the upload is
   confirmed.

A short progress screen covers the upload. If it fails, the user is told and
it is retried on the next start.

### Receipt reading through an Edge Function

- New Edge Function `scan-receipt`. It accepts only signed-in callers, reads
  `GEMINI_API_KEY` from Supabase secrets, and does what
  `GeminiReceiptScanner` does today: the prompt, several photos per request,
  alternating between two models with retries, and telling apart "busy"
  (503 or timeout) from "quota" (429).
- The app sends the compressed photos and gets back the same JSON shape. The
  phone keeps the ML Kit fallback and the existing reason codes, so the scan
  screen does not change.
- `GEMINI_API_KEY` is removed from `app.env` and from the app.

## Setup the owner does

1. Create a Supabase project (free tier) and turn on anonymous sign-ins.
2. Put the project URL and anon key into `app.env`.
3. Install the Supabase CLI and log in, so migrations and the Edge Function
   can be deployed from the repo (`supabase/` folder).
4. Set the Gemini key as a Supabase secret.

## Left to the builder

- Package and file layout, provider wiring, and how cache, outbox and remote
  repositories are composed.
- Whether to test the SQL against a local Supabase (needs Docker) or a
  separate hosted project, and how RLS is tested. RLS must be tested at
  least for "a non-member cannot read or write".
- Backoff timings, wording of the new Czech messages in the existing tone,
  and whether Realtime is added.
- Whether the Gemini retry logic runs in the Edge Function or stays on the
  phone calling a thin proxy, as long as the key never reaches the phone.

## Verification

- Unit tests: outbox (retry, no duplicates, rejection handling), the
  migration id rewrite, and remote repositories against a fake client.
- Two-device check (phone plus emulator): create a group, join by code
  claiming a placeholder, add expenses from both sides including one made in
  airplane mode, settle, and compare totals on both phones.
