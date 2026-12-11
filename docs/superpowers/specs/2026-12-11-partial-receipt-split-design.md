# Partially split receipts

## Why
The payer scans a receipt at the table and doesn't want to assign
everyone's items. They save it with some items unclaimed, and each friend
later opens it and taps their own items. Today saving is blocked until
every item is assigned.

## Goals
- A receipt can be saved while some items are still unassigned, as long as
  every line has a price.
- Until someone claims an item, the payer carries its cost: nobody owes
  anything for it.
- The group page shows **one banner** for receipts that aren't fully split.
  Expense rows stay as they are (no per-row marker).
- Friends claiming at the same time don't lose their taps.

## Non-goals
- Notifications or reminders.
- Locking items so that only their claimer can change them.

## Design
1. **Saving:** "Zkontrolovat" is enabled when there is at least one line and
   every line has a price. Unassigned amounts no longer block it. The summary
   sheet adds a row: "Nerozděleno X Kč · zatím platí <payer>". After a partial
   save the snackbar says that the rest is still waiting to be claimed.
2. **Data:** `expenses.total_amount` is always the real receipt total
   (`grandMinor`), passed explicitly to `addExpense`. Manual expenses keep
   the sum of their shares. Splits hold only what has been claimed.
   The unsplit amount is `total_amount - sum(splits)` (> 0.005 Kč). No schema
   change, because the server doesn't check that splits add up to the total.
3. **Balances:** `BalanceCalculator` credits the payer with the sum of the
   expense's splits, not `totalAmount`. This is identical for fully split
   expenses, and for partial ones the balances still add up to zero.
   `totalSpent` stays the sum of the receipt totals.
4. **Reopening:** `_receiptTotal` comes from `total_amount`, which is now the
   real total, so no phantom discount appears.
5. **Group banner:** if any expense has an unsplit amount, an amber banner
   appears near the top of the group page:
   "Účtenka čeká na rozdělení · X Kč" (or "N účtenky čekají…"). A tap opens
   the receipt's assignment screen. With several receipts, it opens a small
   sheet to pick one.
6. **Expense detail:** one line, "Nerozděleno X Kč", in the sums.
7. **Clashes:** on `BackendConflict` while saving a receipt, the app reloads
   the latest items. It re-applies only what this user *changed* compared with
   the copy they opened, per line and per member (pieces, `everyone`,
   `restToEveryone`), and keeps everyone else's newer claims. It then
   recomputes and saves again (once). Item ids are regenerated on each save,
   so lines are matched by position plus name, quantity and price. If the lines changed
   shape (lines added, removed, or repriced), it keeps today's behaviour:
   a snackbar and a return to the group.

## Approaches considered
- **Payer carries the unclaimed part (chosen):** no debts are invented, and
  the balances add up because only the splits are credited.
- Put the unclaimed part into a split for the payer: this hides the
  "unsplit" state and makes the payer's share look wrong.
- Split the unclaimed part between everyone temporarily: this creates debts
  people didn't have.

## Tests
- Calculator: a partial save gives balances that add up to zero, and the
  payer is credited only with the claimed amount.
- Reopening a partial receipt: the total equals the sum of the lines, and no
  discount appears.
- Conflict merge: this user's pieces are applied over the other person's
  newer claims.
