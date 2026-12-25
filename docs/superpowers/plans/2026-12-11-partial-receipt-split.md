# Partially Split Receipts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Save a receipt with some items unassigned. Others claim their items later, and the group page shows one banner for receipts that aren't fully split.

**Architecture:** `expenses.total_amount` keeps the real receipt total and splits hold only what has been claimed. Balances credit the payer with the sum of the splits, so the unclaimed part rests with the payer. The assignment screen drops the "everything assigned" gate. On a save conflict, it merges this user's changes onto the latest copy and retries once.

**Tech Stack:** Flutter, Riverpod, flutter_test. Supabase stays unchanged.

**Spec:** `docs/superpowers/specs/2026-12-11-partial-receipt-split-design.md`

## Global Constraints
- UI copy is in Czech, in the style of the existing screens.
- No schema or SQL changes.
- Fully split expenses must produce exactly the same balances as before.
- Amounts are compared in minor units (`SplitCalculator.toMinor`). An expense is "unsplit" when `toMinor(total) - sum(toMinor(split)) > 0`.

## Review Focus
- Manual expenses (add_expense_sheet) still store `totalAmount` = the sum of their shares → unsplit is 0. Test in Task 1.
- A receipt saved with **no** claims at all (empty splits) → the payer's balance is unchanged and the banner shows the full total. Test in Task 1.
- A receipt with a discount (total < item sum) that is fully assigned → it is not reported as unsplit. Test in Task 1, because the rounding there puts everything in shares.
- Reopening a partial receipt → `_receiptTotal` equals the sum of the lines, so the summary shows no "Sleva na celý nákup". Covered by storing grandMinor (Task 2). Check it manually in Task 5.
- A conflict where the other person deleted or added a line → no merge, and today's behaviour applies. Test in Task 3.

---

### Task 1: Unsplit amount + balances

**Files:**
- Modify: `lib/core/utils/balance_calculator.dart`
- Modify: `lib/features/groups/application/group_providers.dart` (GroupDetail)
- Test: `test/unit/balance_calculator_test.dart`

**Interfaces:**
- Produces: `BalanceCalculator.unsplitMinor(Expense e, Iterable<ExpenseSplit> splitsOfE) -> int` (≥ 0).
- Produces: `GroupDetail.unsplitOf(String expenseId) -> double` (crowns, 0 when fully split).
- Produces: `GroupDetail.unsplitExpenses -> List<Expense>`, newest first.

- [ ] Step 1: Tests in `balance_calculator_test.dart`:
  - `partial expense: payer credited only with claimed splits`. Expense total 300, payer A, splits {B: 100} → balances A=+100, B=-100, and the sum is 0.
  - `expense with no splits changes nothing`. Total 300, no splits → all 0.
  - `unsplitMinor`: 300 total with splits {A:100, B:100} → 10000. With a full split → 0.
  - Existing tests stay green.
- [ ] Step 2: Run `flutter test test/unit/balance_calculator_test.dart` → the new tests fail.
- [ ] Step 3: In `netBalances`, credit the payer with the sum of the expense's splits instead of `totalAmount`. Add `unsplitMinor`, and add `unsplitOf` / `unsplitExpenses` to GroupDetail using `splits`.
- [ ] Step 4: Run all unit tests (`flutter test test/unit`) → PASS.
- [ ] Step 5: Commit `feat: payer is credited only with claimed shares`.

### Task 2: Save a partially assigned receipt

**Files:**
- Modify: `lib/features/groups/application/group_providers.dart` (`addExpense`)
- Modify: `lib/features/receipt_scan/presentation/assign_items_screen.dart` (gate ~1226, `_save`, `_saveExpense`, `_SummarySheet`)
- Test: `test/unit/group_actions_test.dart`

**Interfaces:**
- `addExpense(..., double? totalAmount)`. When null, it falls back to the sum of the shares, as today.
- `AssignmentResult.canSave -> bool` (in `assignment_calculator.dart`): `lines.isNotEmpty && every line hasPrice`.

- [ ] Step 1: Test in `group_actions_test.dart`: `addExpense with explicit totalAmount keeps it`. Total 300, shares {B:100} → the stored expense has `totalAmount == 300`. Also a test in `assignment_calculator_test.dart`: `canSave` is true with an open priced line and false with an unpriced line.
- [ ] Step 2: Run → FAIL.
- [ ] Step 3: Add the parameter and the getter. Then, in the screen:
  - "Zkontrolovat" is enabled when `result.canSave && !_saving`. Its amount stays muted while `open`.
  - `_saveExpense` passes `totalAmount: SplitCalculator.fromMinor(result.grandMinor)` (pass `result` through).
  - `_SummarySheet`: when `result.openMinor > 0`, add a LeaderRow after the member rows with the label `'Nerozděleno · zatím platí ${payerIsMe ? 'ty' : nameOf(payer)}'`, amount `_kc(result.openMinor)`, in muted style.
  - Snackbar after a partial save: `'Uloženo. Zbývá rozdělit ${_kcMinor(result.openMinor)}, ostatní si položky doplní.'`
- [ ] Step 4: Run `flutter test` → PASS, and `flutter analyze` → no new issues.
- [ ] Step 5: Commit `feat: save a receipt before everything is assigned`.

### Task 3: Merge my taps on a conflict

**Files:**
- Create: `lib/core/utils/assignment_merge.dart`
- Modify: `assign_items_screen.dart` (`_init` keeps the original copy, `_save` catches the conflict)
- Test: `test/unit/assignment_merge_test.dart`

**Interfaces:**
- `class MergeLine { String name; int quantity; double lineTotal; LineAssignment a; }`
- `List<LineAssignment>? AssignmentMerge.merge({required List<MergeLine> original, required List<MergeLine> mine, required List<MergeLine> latest})`. It returns the merged assignment per line of `latest`. It returns `null` when the shapes differ: a different length, or any line at the same index with a different name, quantity or `toMinor(lineTotal)` in original vs latest, or in mine vs original.
- Merge rule per line: start from `latest.a`. For each member whose `pieces` value differs between `original` and `mine`, set it to `mine`. If `everyone` differs between `original` and `mine`, take `mine`, and likewise for `restToEveryone`.

- [ ] Step 1: Tests:
  - `keeps others' new claims and applies mine`. Original {}, mine {A:1}, latest {B:2} → {A:1, B:2}.
  - `my removal wins`. Original {A:1}, mine {}, latest {A:1, B:1} → {B:1}.
  - `everyone flag only when I changed it`.
  - `returns null when a line was added or repriced`.
- [ ] Step 2: Run → FAIL.
- [ ] Step 3: Implement it. In the screen:
  - `_init` stores `_original` (lines + assignments) for edits.
  - In `_save` on `BackendConflict`: `final fresh = await ref.read(groupDetailProvider(widget.groupId).future)`. Build `latest` from `fresh.itemsOf(id)` and run the merge.
  - If it returns non-null and the expense still exists: replace `_lines`/`_assign` with latest + merged, `_editing` = the fresh expense, `_original` = latest, recompute the result, and retry `_saveExpense` once.
  - Otherwise, or on a second failure, keep the current snackbar + `router.go`.
  - On a successful retry, show the snackbar `'Mezitím si někdo vzal položky, spojili jsme to.'`.
- [ ] Step 4: Run `flutter test` → PASS.
- [ ] Step 5: Commit `feat: keep my claims when someone saved the receipt meanwhile`.

### Task 4: Banner on the group page + line in the detail

**Files:**
- Modify: `lib/features/groups/presentation/group_detail_screen.dart` (ListView children, before `_settlementSlip`)
- Modify: `lib/features/expenses/presentation/expense_detail_screen.dart` (sums)
- Test: `test/widget/core_flow_test.dart` (or a new `test/widget/unsplit_banner_test.dart` using the existing fakes)

**Interfaces:** consumes `GroupDetail.unsplitExpenses` / `unsplitOf` from Task 1.

- [ ] Step 1: Widget test `shows one banner for unsplit receipts`. Seed a group with one receipt (total 300, splits {me:100}) → find the text `'Účtenka čeká na rozdělení · 200 Kč'`. A tap navigates to the assign-items route for that expense. A fully split group shows no banner.
- [ ] Step 2: Run → FAIL.
- [ ] Step 3: Implement `_unsplitBanner(BuildContext)`: an `AmberNotice` with an InkWell, using the copy below.
  - One receipt: `'Účtenka čeká na rozdělení · X'`, with a second line in small text: the expense title.
  - n receipts: `n < 5 ? '$n účtenky čekají na rozdělení · X' : '$n účtenek čeká na rozdělení · X'` (X = the summed amount).
  - The tap pushes `RouteNames.assignItems(groupId)` with `AssignItemsArgs(expenseId:)`. With more than one receipt, it first opens a `showPaperSheet` list (title + amount per row).
  - In the expense detail, add `_sumRow('Nerozděleno', unsplit)` when it is > 0.
- [ ] Step 4: Run `flutter test` and `flutter analyze` → PASS / clean.
- [ ] Step 5: Commit `feat: banner for receipts waiting to be split`.

### Task 5: Manual check on the device
- [ ] Run the app (`run` skill). Scan or load the demo receipt, claim one item, and save. Then check:
  - the banner shows the rest,
  - balances: the others owe only what they claimed,
  - reopening the receipt shows no discount note,
  - after claiming the rest, the banner disappears.
- [ ] Record the result in the final message. If Task 3 was not exercised on two phones, say so.
