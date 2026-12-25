# On-Device Receipt Reading Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Read items, quantities, discounts and the total from ML Kit's output by position.

**Architecture:** `receipt_ocr_layout.dart` straightens a photo and groups its words into rows. `receipt_text_parser.dart` turns the rows of all photos into a `ReceiptScanResult`. `mlkit_receipt_scanner.dart` only runs the OCR and maps its types.

**Tech Stack:** Dart, `google_mlkit_text_recognition` 0.14, `flutter_test`. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-23-on-device-receipt-reading-design.md`

## Global Constraints
- The layout and the parser import no ML Kit types.
- `price` = (line total - discount) / quantity.

## Review Focus
- Tilted photo: rows must not mix with their neighbours.
- `0,456 kg`: never read as 0,45 or as a quantity.
- `2  145,00` (quantity, price) versus `1 234,50` (thousands).
- Misread total: dropped rather than shown as a discount.
- Same product bought twice: kept in one photo, joined across overlapping ones.

### Task 1: Rows from positions
**Files:** `lib/features/receipt_scan/data/receipt_ocr_layout.dart`, `test/unit/receipt_text_parser_test.dart`
**Produces:** `OcrWord(text, corners)`, `OcrLine(words)`, `OcrRow`, `List<OcrRow> layoutRows(List<OcrLine>)`
- [x] Failing test: names and prices in separate columns, tilted by -4, 0 and 4 degrees
- [x] Implement, tests pass

### Task 2: Items, quantities, discounts, total, joined photos
**Files:** `lib/features/receipt_scan/data/receipt_text_parser.dart`, the same test file
**Produces:** `ReceiptScanResult parseReceiptPages(List<List<OcrLine>> pages, {String? rawText})`
- [x] Failing tests for each goal and each Review Focus line
- [x] Implement, tests pass

### Task 3: Connect
**Files:** `lib/features/receipt_scan/data/mlkit_receipt_scanner.dart`, `docs/HANDOFF.md`, `docs/ROADMAP.md`, `FEATURES.md`
- [x] Map ML Kit lines to `OcrLine`, parse all photos in one call
- [x] Full `flutter test` and `flutter analyze`
