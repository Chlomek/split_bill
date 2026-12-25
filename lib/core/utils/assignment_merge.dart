import 'assignment_calculator.dart';
import 'split_calculator.dart';

/// One receipt line with its assignment, as compared when merging.
class MergeLine {
  final String name;
  final int quantity;
  final double lineTotal;
  final LineAssignment a;

  const MergeLine({
    required this.name,
    required this.quantity,
    required this.lineTotal,
    required this.a,
  });

  bool sameShape(MergeLine other) =>
      name == other.name &&
      quantity == other.quantity &&
      SplitCalculator.toMinor(lineTotal) ==
          SplitCalculator.toMinor(other.lineTotal);
}

/// Puts what one person changed on a receipt on top of a newer copy that
/// someone else saved meanwhile, so friends claiming items at the same time
/// don't undo each other.
class AssignmentMerge {
  AssignmentMerge._();

  /// [original] is the copy this person opened, [mine] what they have now,
  /// [latest] the copy on the server. Returns the merged assignment for each
  /// line of [latest], or null when the lines themselves changed (added,
  /// removed, renamed or repriced) and a merge would be a guess.
  static List<LineAssignment>? merge({
    required List<MergeLine> original,
    required List<MergeLine> mine,
    required List<MergeLine> latest,
  }) {
    if (original.length != mine.length || original.length != latest.length) {
      return null;
    }
    for (var i = 0; i < original.length; i++) {
      if (!original[i].sameShape(mine[i])) return null;
    }

    // The server keeps no line order, so each line of [latest] is matched
    // to the first unmatched original line of the same name, quantity and
    // price.
    final used = <int>{};
    final result = <LineAssignment>[];
    for (final line in latest) {
      var match = -1;
      for (var i = 0; i < original.length; i++) {
        if (!used.contains(i) && original[i].sameShape(line)) {
          match = i;
          break;
        }
      }
      if (match < 0) return null;
      used.add(match);
      result.add(_mergeLine(original[match].a, mine[match].a, line.a));
    }
    return result;
  }

  /// Three-way merge of one field of the expense (payer, title): mine if I
  /// changed it, otherwise the latest. [ok] is false when both of us changed
  /// it to different values, and the merge should not guess.
  static ({bool ok, T value}) field<T>(T original, T mine, T latest) {
    if (mine == original) return (ok: true, value: latest);
    if (latest == original || latest == mine) return (ok: true, value: mine);
    return (ok: false, value: latest);
  }

  static LineAssignment _mergeLine(
    LineAssignment original,
    LineAssignment mine,
    LineAssignment latest,
  ) {
    var next = latest.copyWith(
      everyone: mine.everyone != original.everyone ? mine.everyone : null,
      restToEveryone: mine.restToEveryone != original.restToEveryone
          ? mine.restToEveryone
          : null,
    );
    final members = {...original.pieces.keys, ...mine.pieces.keys};
    for (final m in members) {
      final mineCount = mine.piecesOf(m);
      if (mineCount != original.piecesOf(m)) {
        next = next.withPieces(m, mineCount);
      }
    }
    return next;
  }
}
