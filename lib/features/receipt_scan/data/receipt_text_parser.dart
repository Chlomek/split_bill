import 'dart:math';

import '../domain/receipt_scan_result.dart';
import '../domain/scanned_receipt_item.dart';
import 'receipt_ocr_layout.dart';

/// Reads one receipt from the recognised text of its photos.
///
/// Everything here errs towards showing too much: a wrong line is easy to
/// delete on the next screen, a missing one is easy to overlook.
ReceiptScanResult parseReceiptPages(
  List<List<OcrLine>> pages, {
  String? rawText,
}) {
  final rows = _joinPages([for (final page in pages) _readPage(page)]);
  final reader = _ItemReader()..read(rows);
  final total = _findTotal(rows, reader);
  return ReceiptScanResult(
    items: [
      for (final item in reader.items)
        // A free or cancelled item would block saving as a line with no price.
        if (item.total - item.discount >= 0.005) item.toScanned(),
    ],
    totalAmount: total,
    generalDiscount: reader.generalDiscount > 0 ? reader.generalDiscount : null,
    merchantName: _findMerchant(rows),
    rawText: rawText,
    scannerType: ReceiptScannerType.mlKit,
    isAiProcessed: false,
  );
}

// ---------------------------------------------------------------------
// Text helpers
// ---------------------------------------------------------------------

/// Lower case without Czech, Slovak, German and Polish accents.
String _plain(String text) {
  const from = 'áäąčćďéěëęíłľĺňńóôöřŕšśťúůüýžźż';
  const to = 'aaaccdeeeeilllnnooorrsstuuuyzzz';
  final out = StringBuffer();
  for (final ch in text.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString();
}

List<String> _wordsOf(String plain) =>
    RegExp(r'[a-z0-9]+').allMatches(plain).map((m) => m[0]!).toList();

int _letters(String text) =>
    RegExp(r'\p{L}', unicode: true).allMatches(text).length;

/// 1 for equal texts, 0 for completely different ones.
double _similarity(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  var previous = List.generate(b.length + 1, (i) => i);
  for (var i = 0; i < a.length; i++) {
    final current = [i + 1];
    for (var j = 0; j < b.length; j++) {
      current.add(
        min(
          min(current[j], previous[j + 1]) + 1,
          previous[j] + (a[i] == b[j] ? 0 : 1),
        ),
      );
    }
    previous = current;
  }
  return 1 - previous.last / max(a.length, b.length);
}

bool _same(double a, double b, [double tolerance = 0.015]) =>
    (a - b).abs() <= tolerance;

double _number(String text) =>
    double.parse(text.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.'));

// ---------------------------------------------------------------------
// One row
// ---------------------------------------------------------------------

/// "2 x 45,00", "0,456 kg x 39,90" or "3 ks" (without a unit price).
class _Multiple {
  final double count;
  final double? unit;

  const _Multiple(this.count, this.unit);

  double? get product =>
      unit == null ? null : (count * unit! * 100).roundToDouble() / 100;

  /// Pieces; weighed goods count as one.
  int get pieces =>
      count >= 1 && count == count.roundToDouble() ? count.round() : 1;
}

enum _Kind { item, discount, savings, subtotal, total, payment, other }

class _Row {
  String label;
  double? amount;
  _Multiple? multiple;
  final double gapAbove;
  late final String plain = _plain(label);
  late final _Kind kind = _kindOf(this);

  /// "2 145,00" may be 2145, or two pieces for 145.
  final (int, double)? alternative;

  /// Below the total on its photo.
  bool footer = false;

  _Row(this.label, this.amount, this.multiple, this.gapAbove, this.alternative);

  bool get hasName => _letters(label) >= 2;

  /// "K úhradě" is what was paid; "Celkem" may be before rounding.
  bool get isFinalTotal =>
      RegExp(r'\b(uhrade|platbe|zaplaceni|due|zahlen)\b').hasMatch(plain);
}

const _discountWords = {
  'sleva', 'slevy', 'slevu', 'storno', 'kupon', 'rabat', 'discount', 'coupon',
  'voucher', //
};
const _wholePurchaseWords = {
  'kupon', 'coupon', 'voucher', 'karta', 'nakup', 'nakupu', 'clubcard',
  'bonus', 'ucet', 'uctu', //
};
const _totalWords = {
  'celkem', 'total', 'suma', 'summe', 'gesamt', 'razem', 'soucet', 'spolu',
  'uhrade', 'platbe', 'zaplaceni', 'zahlen', 'due', //
};

/// Words that may stand next to a total word on the same row.
const _totalCompany = {
  'cena', 'castka', 'celkova', 'czk', 'eur', 'hotovosti', 'hotove',
  'kartou', 'amount', 'grand', 'celkom', //
};
final _never = RegExp(
  r'\b(uspora|uspor\w*|usetril\w*|dph|vat|tax|mwst|ico|dic|uctenka|datum|'
  r'pokladna|pokladni|obsluha|eet|fik|bkp|pkp|zaokrouhlen\w*|sazba|doklad\w*|'
  r'vraceno|telefon|www|polozek|po sleve)\b',
);
final _payment = RegExp(
  r'^(\w+ )?(hotovost\w*|hotove|kart[ay]|kartou|platba|platebni|visa|'
  r'mastercard|maestro|uhrazeno|zaplaceno|placeno|cash|card)\b',
);
final _notItemStart = RegExp(
  r'^(\w+ )?(vratit|zpet|stul|zaklad|tel|change|netto|brutto|celkem|celkova)\b',
);
final _date = RegExp(r'\b\d{1,2}\.\s?\d{1,2}\.\s?\d{4}\b');

_Kind _kindOf(_Row row) {
  // "Celkem vč. DPH" is a total, "Celkem DPH" is not.
  final text = row.plain.replaceAll(
    RegExp(r'\b(vc|vcetne|s|incl|inkl)\b\.?\s*(dph|vat|mwst)\b'),
    ' ',
  );
  final words = _wordsOf(text);
  final long = words.where((w) => w.length > 2 && _letters(w) > 2).toList();
  bool isTotal(String w) =>
      _totalWords.contains(w) ||
      (w.length == 6 && _similarity(w, 'celkem') > 0.8);
  if (long.any(isTotal) &&
      long.every((w) => isTotal(w) || _totalCompany.contains(w))) {
    return _Kind.total;
  }
  if (RegExp(r'\b(mezisoucet|medzisucet|subtotal)\b').hasMatch(text)) {
    return _Kind.subtotal;
  }
  final joined = words.join(' ');
  if (_never.hasMatch(joined) || _date.hasMatch(row.label)) return _Kind.other;
  if (row.amount != null &&
      words.any(_discountWords.contains) &&
      words.any(const {'celkem', 'celkova', 'celkove'}.contains)) {
    return _Kind.savings;
  }
  if ((row.amount ?? 0) < 0 ||
      (row.amount != null && words.any(_discountWords.contains))) {
    return _Kind.discount;
  }
  if (_payment.hasMatch(joined)) return _Kind.payment;
  if (_notItemStart.hasMatch(joined)) return _Kind.other;
  return _Kind.item;
}

// ---------------------------------------------------------------------
// One photo
// ---------------------------------------------------------------------

// A single space joins words of one phrase, two spaces mean a column gap.
const _whole = r'(\d{1,2}(?: \d{3})+|\d{1,3}(?:\.\d{3})+|\d+)';
const _start = r'(?<![\d.,:/])(-\s?)?';
const _currency = r'(?:[Kk][čcČC]|CZK|EUR|€)';

/// A VAT code such as the B in "19,90B".
const _vatCode = r'\s*[A-EX*]?$';
final _decimalAmount = RegExp(
  '$_start$_whole(?:[.,] ?| [.,])(\\d{2})(\\s?-)?\\s*$_currency?$_vatCode',
);
final _dashAmount = RegExp(
  '$_start$_whole ?, ?(?=-)()(-+)\\s*$_currency?$_vatCode',
);
final _currencyAmount = RegExp('$_start$_whole()() ?$_currency$_vatCode');
final _bareAmount = RegExp(r'(?:^|\s\s)(-)?(\d{1,5})()()$');
final _looseBareAmount = RegExp(r'(?<![\d.,:/])(-)?(\d{1,6})()()$');

final _multiplePattern = RegExp(
  r'(?<![\d.,])(\d{1,5}(?:[.,]\d{1,3})?)\s*(?:ks|kg|g|l|pcs)?\.?\s*[x×*]\s*'
  '(\\d{1,5}(?:[.,] ?\\d{1,3})?)(?![\\d.,])(?:\\s?(ks|kg|ml|cl|g|l|$_currency))?'
  r'(?: ?/ ?(?:kg|ks|l))?(?![a-z])',
  caseSensitive: false,
);
final _pieces = RegExp(
  r'(?:^(\d{1,3}) (?:ks|pcs)\b\.?)|(?:(?<![\d.,])(\d{1,3}) (?:ks|pcs)\.?\s*$)',
  caseSensitive: false,
);
final _leadingTimes = RegExp(r'^(\d{1,2}) ?[x×]\s+', caseSensitive: false);

String _rowText(OcrRow row) {
  final out = StringBuffer();
  for (var i = 0; i < row.words.length; i++) {
    if (i > 0) {
      final gap = row.words[i].left - row.words[i - 1].right;
      out.write(gap > row.charWidth * 1.8 ? '  ' : ' ');
    }
    var text = row.words[i].text.replaceAll(RegExp('[−–—]'), '-');
    // Letters that are often read instead of digits in a price.
    if (RegExp(r'^-?[\dOolI|]+[.,][\dOo]{2}[A-E]?$').hasMatch(text) &&
        text.contains(RegExp(r'\d'))) {
      text = text
          .replaceAll(RegExp('[Oo]'), '0')
          .replaceAll(RegExp('[lI|]'), '1');
    }
    out.write(text);
  }
  return out.toString();
}

/// Right edge of the last word with a digit.
double _amountEdge(OcrRow row) => row.words
    .lastWhere(
      (w) => w.text.contains(RegExp(r'\d')),
      orElse: () => row.words.last,
    )
    .right;

RegExpMatch? _printedAmount(String text) =>
    _decimalAmount.firstMatch(text) ??
    _dashAmount.firstMatch(text) ??
    _currencyAmount.firstMatch(text);

List<_Row> _readPage(List<OcrLine> lines) {
  final layout = layoutRows(lines);
  if (layout.isEmpty) return [];
  final texts = layout.map(_rowText).toList();

  // The price column is where most row-ending amounts are right aligned.
  final edges = [
    for (var i = 0; i < layout.length; i++)
      if (_printedAmount(texts[i]) != null || _bareAmount.hasMatch(texts[i]))
        _amountEdge(layout[i]),
  ];
  final tolerance = layout.first.charWidth * 3;
  double? column;
  var inColumn = 1;
  for (final edge in edges) {
    final count = edges.where((e) => (e - edge).abs() <= tolerance).length;
    if (count > inColumn || (count == inColumn && edge > (column ?? edge))) {
      column = edge;
      inColumn = count;
    }
  }
  final wholePrices =
      inColumn >= 3 && texts.where((t) => _printedAmount(t) != null).length < 3;
  final words = layout.expand((r) => r.words);
  final width =
      words.map((w) => w.right).reduce(max) -
      words.map((w) => w.left).reduce(min);

  final rows = <_Row>[];
  for (var i = 0; i < layout.length; i++) {
    final edge = _amountEdge(layout[i]);
    var match = _printedAmount(texts[i]);
    if (match != null &&
        column != null &&
        inColumn >= 3 &&
        edge < column - width * 0.3) {
      match = null; // e.g. the size in "Pivo 0,50"
    }
    if (match == null && column != null && (edge - column).abs() <= tolerance) {
      // Next to a long name there is no gap left before the price.
      match =
          _bareAmount.firstMatch(texts[i]) ??
          (wholePrices ? _looseBareAmount.firstMatch(texts[i]) : null);
    }
    final row = _readRow(texts[i], match, layout[i].gapAbove);
    if (row.label.isNotEmpty || row.amount != null || row.multiple != null) {
      rows.add(row);
    }
  }

  // A total whose amount is a plain number close by, or on the row below.
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row.kind != _Kind.total || row.amount != null) continue;
    final loose = _looseBareAmount.firstMatch(row.label);
    if (loose != null) {
      row.amount = _number(loose[2]!);
    } else if (i + 1 < rows.length &&
        rows[i + 1].label.isEmpty &&
        rows[i + 1].multiple == null &&
        rows[i + 1].gapAbove < 2.5) {
      row.amount = rows.removeAt(i + 1).amount;
    }
  }
  final totalAt = rows.indexWhere(
    (r) => r.kind == _Kind.total && r.amount != null,
  );
  if (totalAt >= 0) {
    for (final row in rows.skip(totalAt + 1)) {
      row.footer = true;
    }
  }
  return rows;
}

/// "1.234,50" as "1234.50"; a space between thousands stays.
String _plainAmount(RegExpMatch match) =>
    '${match[2]!.replaceAll('.', '')}.${match[3]!.isEmpty ? '00' : match[3]}';

_Row _readRow(String text, RegExpMatch? match, double gapAbove) {
  double? amount;
  (int, double)? alternative;
  var label = text;

  _Multiple? multiple;
  final times = _multiplePattern.firstMatch(text);
  final size = times?[3]?.toLowerCase();
  if (times != null && !const {'l', 'ml', 'cl', 'g'}.contains(size)) {
    var count = times[1]!, unit = times[2]!;
    // "2,90 x 10": the price comes first.
    if (count.contains(RegExp('[.,]')) && !unit.contains(RegExp('[.,]'))) {
      (count, unit) = (unit, count);
    }
    final found = _Multiple(_number(count), _number(unit));
    // "Pivo 2 x 45,00": that amount is the unit price, not the line total.
    final lineTotal = match != null && match.start >= times.end ? match : null;
    final rest = text.replaceRange(
      times.start,
      lineTotal == null ? text.length : times.end,
      '  ',
    );
    // "33 x 33" in a name is a size, not a quantity.
    final fits = lineTotal != null
        ? found.count != found.count.roundToDouble() ||
              _same(found.product!, _number(_plainAmount(lineTotal)), 0.02)
        : unit.contains(RegExp('[.,]')) || _letters(rest) < 2;
    if (fits) {
      multiple = found;
      match = lineTotal;
      label = rest;
    }
  }

  if (match != null) {
    amount = _number(_plainAmount(match));
    final parts = _plainAmount(match).split(' ');
    if (parts.length == 2) {
      alternative = (int.parse(parts[0]), _number(parts[1]));
    }
    final tail = text.substring(match.start);
    label = label.substring(0, label.length - tail.length);
    final minus = match[1];
    final trailingMinus =
        (match[4] ?? '').trim() == '-' && match[3]!.isNotEmpty;
    final spaced = minus != null && minus.length > 1;
    if (trailingMinus ||
        (minus != null &&
            (!spaced ||
                _wordsOf(_plain(label)).any(_discountWords.contains)))) {
      amount = -amount;
    }

    // Quantity and unit price in their own columns: "Čaj  2  40,00  80,00".
    if (multiple == null) {
      final columns = RegExp(
        r'(?<![\d.,])(\d{1,3})\s+(\d+[.,]\d{2})\s*$',
      ).firstMatch(label);
      final single = RegExp(r'\s(\d+[.,]\d{2})\s*$').firstMatch(label);
      if (columns != null) {
        final found = _Multiple(_number(columns[1]!), _number(columns[2]!));
        if (_same(found.product!, amount)) {
          multiple = found;
          label = label.substring(0, columns.start);
        }
      }
      if (multiple == null &&
          single != null &&
          _same(_number(single[1]!), amount)) {
        label = label.substring(0, single.start);
      }
    }
  }

  if (multiple == null) {
    label = label.trim();
    final pieces = _leadingTimes.firstMatch(label) ?? _pieces.firstMatch(label);
    if (pieces != null) {
      final count =
          pieces[1] ?? (pieces.groupCount > 1 ? pieces[2] : null) ?? '1';
      if (int.parse(count) > 0) multiple = _Multiple(_number(count), null);
      label = label.replaceRange(pieces.start, pieces.end, '');
    }
  }
  label = label
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s*\-_=:.,;|#]+|[\s*\-_=:.,;|#]+$'), '');
  return _Row(label, amount, multiple, gapAbove, alternative);
}

// ---------------------------------------------------------------------
// Several photos
// ---------------------------------------------------------------------

/// Joins the parts of a receipt and drops rows visible on two photos. The
/// photos may come in any order, so the clearest overlaps are joined first.
List<_Row> _joinPages(List<List<_Row>> pages) {
  final parts = List.of(pages);
  while (parts.length > 1) {
    var best = 0, first = 0, second = 0, skip = 0;
    void consider(int a, int b) {
      final (score, rows) = _overlap(parts[a], parts[b]);
      if (score > best) (best, first, second, skip) = (score, a, b, rows);
    }

    for (var i = 0; i < parts.length; i++) {
      for (var j = i + 1; j < parts.length; j++) {
        consider(i, j);
        consider(j, i);
      }
    }
    if (best == 0) break;
    parts[min(first, second)] = [...parts[first], ...parts[second].skip(skip)];
    parts.removeAt(max(first, second));
  }
  return [for (final part in parts) ...part];
}

/// How well the end of [a] matches the start of [b] (0 for no overlap), and
/// how many rows of [b] are already in [a]. Tolerates a few rows that were
/// misread or missed on one of the photos.
(int, int) _overlap(List<_Row> a, List<_Row> b) {
  bool match(_Row x, _Row y) {
    if ((x.amount == null) != (y.amount == null)) return false;
    if (x.amount != null && !_same(x.amount!, y.amount!)) return false;
    if (x.multiple?.count != y.multiple?.count ||
        x.multiple?.unit != y.multiple?.unit) {
      return false;
    }
    return _similarity(x.plain, y.plain) >= 0.7;
  }

  var scores = [for (var j = 0; j <= b.length; j++) -j];
  for (final row in a) {
    final next = [0];
    for (var j = 0; j < b.length; j++) {
      next.add(
        max(
          scores[j] + (match(row, b[j]) ? 2 : -1),
          max(scores[j + 1], next[j]) - 1,
        ),
      );
    }
    scores = next;
  }
  final best = scores.reduce(max);
  final rows = scores.indexOf(best);
  return best >= 3 || (best == 2 && rows == 1) ? (best, rows) : (0, 0);
}

// ---------------------------------------------------------------------
// Items
// ---------------------------------------------------------------------

class _Item {
  final String name;
  double total;
  int quantity;
  double discount = 0;
  final (int, double)? alternative;

  _Item(this.name, this.total, this.quantity, this.alternative);

  /// The app stores the price of one piece after its discount.
  ScannedReceiptItem toScanned() => ScannedReceiptItem(
    name: name,
    price: (total - discount) / quantity,
    quantity: quantity,
    discount: discount,
  );
}

class _ItemReader {
  final items = <_Item>[];
  double generalDiscount = 0;

  double get sum =>
      items.fold(0.0, (s, i) => s + i.total - i.discount) - generalDiscount;

  void read(List<_Row> rows) {
    _readLeadingNumbers(rows);
    final lastTotal = rows.lastIndexWhere(
      (r) => r.kind == _Kind.total && r.amount != null,
    );
    _Row? name; // a name still waiting for its price
    _Row? above; // a quantity printed above its item
    var afterItem = false;
    var afterSubtotal = false;

    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row.footer) {
        // A coupon between "Celkem" and "K úhradě".
        if (row.kind == _Kind.discount && i < lastTotal) {
          generalDiscount += row.amount!.abs();
        }
        continue;
      }
      if (row.gapAbove > 2.5) name = null;
      final multiple = row.multiple;
      final value = row.amount ?? multiple?.product;

      if (row.kind == _Kind.discount) {
        _discount(row, afterSubtotal);
        name = above = null;
      } else if (row.kind != _Kind.item) {
        afterSubtotal |= row.kind == _Kind.subtotal;
        name = above = null;
        afterItem = false;
      } else if (row.hasName) {
        if (value == null) {
          name = row;
          continue;
        }
        final fits =
            above != null &&
            (above.multiple!.unit == null ||
                _same(above.multiple!.product!, value));
        _add(row.label, value, multiple ?? (fits ? above.multiple : null), row);
        name = above = null;
        afterItem = true;
      } else if (name != null && value != null) {
        _add(name.label, value, multiple ?? name.multiple, row);
        name = above = null;
        afterItem = true;
      } else if (multiple != null) {
        if (!(afterItem && _describesLast(row))) {
          if (row.amount != null && items.isNotEmpty) {
            _add('Položka', row.amount!, multiple, row);
          } else {
            above = row;
          }
        }
        afterItem = false;
      } else if (value != null && items.isNotEmpty) {
        // A price whose name was not recognised: better shown than lost.
        _add('Položka', value, null, row);
        afterItem = false;
      }
    }
  }

  void _add(String name, double total, _Multiple? multiple, _Row row) {
    if (total <= 0) return;
    items.add(_Item(name, total, multiple?.pieces ?? 1, row.alternative));
  }

  /// A quantity row that belongs to the item printed above it.
  bool _describesLast(_Row row) {
    if (items.isEmpty) return false; // the row above had a zero price
    final last = items.last;
    final multiple = row.multiple!;
    final total = row.amount ?? multiple.product;
    if (last.quantity != 1 || (total ?? 1) <= 0) return false;
    if (total != null && !_same(last.total, total)) {
      // The item's own row shows the price of one piece.
      final unit = multiple.unit;
      if (unit == null || !_same(last.total, unit)) return false;
      last.total = total;
    }
    last.quantity = multiple.pieces;
    return true;
  }

  void _discount(_Row row, bool afterSubtotal) {
    final amount = row.amount!.abs();
    final words = _wordsOf(row.plain);
    final named = words
        .where((w) => _letters(w) >= 3 && !_discountWords.contains(w))
        .toList();
    _Item? target;
    if (named.isNotEmpty) {
      for (final item in items.reversed) {
        final own = _wordsOf(_plain(item.name));
        final hits = named.where(
          (w) => own.any((o) => _similarity(o, w) >= 0.75),
        );
        if (hits.length / named.length >= 0.6) {
          target = item;
          break;
        }
      }
    }
    if (target == null &&
        !afterSubtotal &&
        items.isNotEmpty &&
        // Other negative rows, such as returned bottles, stand on their own.
        (words.isEmpty || words.any(_discountWords.contains)) &&
        !words.any(_wholePurchaseWords.contains)) {
      target = items.last;
    }
    if (target != null && target.discount + amount <= target.total) {
      target.discount += amount;
    } else {
      generalDiscount += amount;
    }
  }

  /// Numbers at the start of most items are quantities, unless they count
  /// the lines. A lone one ("7 Days") belongs to the name.
  void _readLeadingNumbers(List<_Row> rows) {
    final pattern = RegExp(r'^(\d{1,3}) (?=\D{2})');
    final priced = [
      for (final r in rows)
        if (!r.footer && r.kind == _Kind.item && r.hasName && r.amount != null)
          r,
    ];
    final numbered = priced.where((r) => pattern.hasMatch(r.label)).toList();
    if (numbered.length < 2 || numbered.length < priced.length * 0.6) return;
    final numbers = [
      for (final r in numbered) int.parse(pattern.firstMatch(r.label)![1]!),
    ];
    final counting =
        numbers.length >= 3 &&
        Iterable.generate(
          numbers.length - 1,
        ).every((i) => numbers[i + 1] > numbers[i]);
    for (var i = 0; i < numbered.length; i++) {
      final row = numbered[i];
      row.label = row.label.replaceFirst(pattern, '');
      if (!counting && numbers[i] > 0) {
        row.multiple ??= _Multiple(numbers[i].toDouble(), null);
      }
    }
  }
}

// ---------------------------------------------------------------------
// Total and shop
// ---------------------------------------------------------------------

/// The amount paid, or null when it can't be trusted. The next screen
/// spreads any difference from the items over everyone as a tip or discount,
/// so a misread total would quietly change what people owe.
double? _findTotal(List<_Row> rows, _ItemReader reader) {
  final totals = [
    for (final r in rows)
      if (r.kind == _Kind.total && (r.amount ?? 0) > 0) r,
  ];
  // Final totals first; otherwise in the printed order.
  final ordered = [
    ...totals.where((r) => r.isFinalTotal),
    ...totals.where((r) => !r.isFinalTotal),
  ];

  if (ordered.isNotEmpty) {
    final limit = ordered.map((r) => r.amount!).reduce(max);
    for (final item in reader.items) {
      final other = item.alternative;
      if (other != null && other.$2 > item.discount && item.total > limit + 1) {
        item.total = other.$2;
        if (item.quantity == 1 && other.$1 > 0) item.quantity = other.$1;
      }
    }
  }

  // Cash totals are rounded to whole crowns.
  const rounding = 1.0;
  final expected = reader.sum;
  for (final row in ordered) {
    if (_same(row.amount!, expected, rounding)) return row.amount;
  }
  // "Celková sleva" usually repeats discounts already counted. It is a
  // discount of its own only when the total can't be explained without it.
  for (final savings in rows.where((r) => r.kind == _Kind.savings)) {
    final amount = savings.amount!.abs();
    for (final row in ordered) {
      if (_same(row.amount!, expected - amount, rounding)) {
        reader.generalDiscount += amount;
        return row.amount;
      }
    }
  }
  if (ordered.isNotEmpty) {
    final total = ordered.first.amount!;
    final confirmed = rows.any(
      (r) =>
          !identical(r, ordered.first) &&
          (r.kind == _Kind.total || r.kind == _Kind.payment) &&
          r.amount != null &&
          _same(r.amount!, total, rounding),
    );
    // Above the items it stays: a missed line then shows as a difference.
    if (total > expected || confirmed) return total;
  }
  // Without it the coupon would be lost.
  return reader.generalDiscount > 0 && expected > 0 ? expected : null;
}

const _chains = {
  'tesco': 'Tesco', 'albert': 'Albert', 'lidl': 'Lidl', 'billa': 'Billa',
  'kaufland': 'Kaufland', 'penny': 'Penny', 'globus': 'Globus',
  'makro': 'Makro', 'coop': 'COOP', 'rossmann': 'Rossmann', 'teta': 'Teta',
  'ikea': 'IKEA', 'zabka': 'Žabka', 'kfc': 'KFC',
  'mcdonald': "McDonald's", 'mcdonalds': "McDonald's",
  'starbucks': 'Starbucks', //
};
final _venue = RegExp(
  r'\b(restaurace|restaurant|hospoda|hostinec|pivnice|pivovar|kavarna|cafe|'
  r'caffe|bistro|pizzerie|pizzeria|bar|pub|pekarna|pekarstvi|cukrarna|'
  r'vinarna|jidelna|hotel)\b',
);

/// The shop's name when it is clearly one, since it becomes the title.
String? _findMerchant(List<_Row> rows) {
  final header = rows
      .takeWhile((r) => r.kind != _Kind.item || r.amount == null)
      .where((r) => r.amount == null && r.kind == _Kind.item)
      .take(8)
      .toList();
  for (final row in header) {
    for (final word in _wordsOf(row.plain)) {
      final chain = _chains[word];
      if (chain != null) return chain;
    }
  }
  for (final row in header) {
    if (row.label.length <= 40 &&
        !row.label.contains(RegExp(r'\d')) &&
        _venue.hasMatch(row.plain)) {
      return row.label;
    }
  }
  return null;
}
