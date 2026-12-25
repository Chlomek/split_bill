import 'dart:math';

/// One recognised word. [corners] go clockwise from the start of the text:
/// top left, top right, bottom right, bottom left.
class OcrWord {
  final String text;
  final List<Point<double>> corners;

  const OcrWord(this.text, this.corners);
}

/// Words the text recognition returned together, in reading order.
class OcrLine {
  final List<OcrWord> words;

  const OcrLine(this.words);
}

/// A word on the straightened photo.
class PlacedWord {
  final String text;
  final double left, right, top, bottom;

  const PlacedWord(this.text, this.left, this.right, this.top, this.bottom);

  double get middle => (top + bottom) / 2;
  double get height => bottom - top;
}

/// One printed row, words from left to right.
class OcrRow {
  final List<PlacedWord> words;

  /// Distance from the row above, in text heights; 0 for the first row.
  final double gapAbove;

  /// Typical width of one character on this photo.
  final double charWidth;

  const OcrRow(this.words, this.gapAbove, this.charWidth);
}

double median(List<double> values) =>
    values.isEmpty ? 0 : (List.of(values)..sort())[values.length ~/ 2];

/// Straightens one photo and groups its words into printed rows, top to
/// bottom. Receipts print names and prices in separate columns, which the
/// text recognition often returns apart.
List<OcrRow> layoutRows(List<OcrLine> lines) {
  final usable = [
    for (final line in lines)
      [
        for (final word in line.words)
          if (word.text.trim().isNotEmpty && word.corners.length == 4) word,
      ],
  ].where((words) => words.isNotEmpty).toList();
  if (usable.isEmpty) return const [];

  // The direction of the text: long lines count more, as they are measured
  // more precisely.
  var dx = 0.0, dy = 0.0;
  for (final words in usable) {
    final start = words.first.corners[0] + words.first.corners[3];
    final end = words.last.corners[1] + words.last.corners[2];
    dx += end.x - start.x;
    dy += end.y - start.y;
  }
  final angle = -atan2(dy, dx);
  final c = cos(angle), s = sin(angle);

  PlacedWord place(OcrWord word) {
    final x = [for (final p in word.corners) p.x * c - p.y * s];
    final y = [for (final p in word.corners) p.x * s + p.y * c];
    return PlacedWord(
      word.text.trim(),
      (x[0] + x[3]) / 2,
      (x[1] + x[2]) / 2,
      (y[0] + y[1]) / 2,
      (y[2] + y[3]) / 2,
    );
  }

  final pieces = [
    for (final words in usable)
      words.map(place).toList()..sort((a, b) => a.left.compareTo(b.left)),
  ]..sort((a, b) => a.first.left.compareTo(b.first.left));
  final all = pieces.expand((p) => p);
  final height = median([for (final w in all) w.height]);
  final charWidth = median([
    for (final w in all) (w.right - w.left) / w.text.length,
  ]);

  // From left to right, each piece continues the row whose end is closest in
  // height. Comparing neighbouring ends copes with slightly curved paper.
  final rows = <List<PlacedWord>>[];
  for (final piece in pieces) {
    List<PlacedWord>? best;
    var bestDistance = double.infinity;
    for (final row in rows) {
      if (row.last.right > piece.first.left + charWidth) continue;
      final distance = (row.last.middle - piece.first.middle).abs();
      if (distance < bestDistance) {
        best = row;
        bestDistance = distance;
      }
    }
    if (best != null && bestDistance <= height * 0.6) {
      best.addAll(piece);
    } else {
      rows.add(List.of(piece));
    }
  }

  double middle(List<PlacedWord> row) =>
      median([for (final w in row) w.middle]);
  rows.sort((a, b) => middle(a).compareTo(middle(b)));
  return [
    for (var i = 0; i < rows.length; i++)
      OcrRow(
        rows[i],
        i == 0 || height <= 0
            ? 0
            : (middle(rows[i]) - middle(rows[i - 1])) / height,
        charWidth,
      ),
  ];
}
