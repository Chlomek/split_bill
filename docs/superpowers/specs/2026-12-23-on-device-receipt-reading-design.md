# Better on-device receipt reading

Approved in conversation on 2026-12-23.

## Why
When the AI can't read a receipt (offline, overloaded, over its limit), the
phone's own reading should need a line or two of fixing, not retyping. On a
real Tesco receipt it found 1 item and no total, because the names and the
prices came back as separate columns.

## Goals
- Pair names and prices by their position on the photo, also when tilted.
- Prices: `19,90B`, `1 234,50`, `45,-`, `19, 90`. Whole numbers only in the
  price column.
- Quantities: `2 x 45,00`, `3 ks`, on the item's row or a neighbouring one.
  Weighed goods are one piece at the printed price.
- Discounts come off the item they name, or else the item above. Coupons on
  the whole purchase stay separate.
- VAT, subtotals, payment, change, dates and company IDs are not items.
- Total found even when its amount is in the other column.
- Overlapping photos are joined; repeats within one photo are kept.
- Shop name only when it is recognisable.

## Constraints
- The assignment screen turns any gap between the total and the items into a
  tip or discount for everybody. A total that is lower than the items with
  nothing on the receipt to back it up is therefore dropped (`null`).
- `ScannedReceiptItem.price` is the price of one piece after its discount.

## Non-goals
Screens and texts, the AI reader, recovering text that OCR misread.

## Approaches
- **Rows by position (chosen):** same OCR, new pure-Dart reading of its
  output, testable without a phone.
- Looser patterns on the current text: quick, but can't join columns.
- A small AI model on the phone: large download, too slow on many phones.
