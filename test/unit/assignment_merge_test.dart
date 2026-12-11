import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/core/utils/assignment_calculator.dart';
import 'package:split_bill/core/utils/assignment_merge.dart';

MergeLine ml(
  LineAssignment a, {
  String name = 'pivo',
  int qty = 2,
  double total = 100,
}) => MergeLine(name: name, quantity: qty, lineTotal: total, a: a);

void main() {
  test("keeps others' new claims and applies mine", () {
    final merged = AssignmentMerge.merge(
      original: [ml(LineAssignment.none)],
      mine: [
        ml(const LineAssignment(pieces: {'A': 1})),
      ],
      latest: [
        ml(const LineAssignment(pieces: {'B': 1})),
      ],
    );
    expect(merged!.single.pieces, {'A': 1, 'B': 1});
  });

  test('my removal wins', () {
    final merged = AssignmentMerge.merge(
      original: [
        ml(const LineAssignment(pieces: {'A': 1})),
      ],
      mine: [ml(LineAssignment.none)],
      latest: [
        ml(const LineAssignment(pieces: {'A': 1, 'B': 1})),
      ],
    );
    expect(merged!.single.pieces, {'B': 1});
  });

  test('lines I did not touch take the latest copy', () {
    final merged = AssignmentMerge.merge(
      original: [
        ml(LineAssignment.none),
        ml(LineAssignment.none, name: 'x'),
      ],
      mine: [
        ml(const LineAssignment(pieces: {'A': 1})),
        ml(LineAssignment.none, name: 'x'),
      ],
      latest: [
        ml(LineAssignment.none),
        ml(const LineAssignment(everyone: true), name: 'x'),
      ],
    );
    expect(merged![0].pieces, {'A': 1});
    expect(merged[1].everyone, isTrue);
  });

  test('everyone flag only when I changed it', () {
    final mineChanged = AssignmentMerge.merge(
      original: [ml(LineAssignment.none)],
      mine: [ml(const LineAssignment(everyone: true))],
      latest: [
        ml(const LineAssignment(pieces: {'B': 1})),
      ],
    );
    expect(mineChanged!.single.everyone, isTrue);
    expect(mineChanged.single.pieces, {'B': 1});

    final mineSame = AssignmentMerge.merge(
      original: [ml(LineAssignment.none)],
      mine: [
        ml(const LineAssignment(pieces: {'A': 1})),
      ],
      latest: [ml(const LineAssignment(restToEveryone: true))],
    );
    expect(mineSame!.single.restToEveryone, isTrue);
    expect(mineSame.single.everyone, isFalse);
  });

  test('returns null when a line was added or repriced', () {
    expect(
      AssignmentMerge.merge(
        original: [ml(LineAssignment.none)],
        mine: [ml(LineAssignment.none)],
        latest: [
          ml(LineAssignment.none),
          ml(LineAssignment.none, name: 'y'),
        ],
      ),
      isNull,
    );
    expect(
      AssignmentMerge.merge(
        original: [ml(LineAssignment.none)],
        mine: [ml(LineAssignment.none)],
        latest: [ml(LineAssignment.none, total: 120)],
      ),
      isNull,
    );
    expect(
      AssignmentMerge.merge(
        original: [ml(LineAssignment.none)],
        mine: [ml(LineAssignment.none, name: 'renamed')],
        latest: [ml(LineAssignment.none)],
      ),
      isNull,
    );
  });

  test('matches lines by content when the server returns another order', () {
    final merged = AssignmentMerge.merge(
      original: [
        ml(LineAssignment.none),
        ml(LineAssignment.none, name: 'x'),
      ],
      mine: [
        ml(const LineAssignment(pieces: {'A': 2})),
        ml(LineAssignment.none, name: 'x'),
      ],
      latest: [
        ml(const LineAssignment(pieces: {'B': 1}), name: 'x'),
        ml(LineAssignment.none),
      ],
    );
    expect(merged![0].pieces, {'B': 1});
    expect(merged[1].pieces, {'A': 2});
  });

  test(
    'field: takes theirs unless I changed it; both changed is a conflict',
    () {
      // I didn't change the payer, they did: theirs wins.
      expect(AssignmentMerge.field('A', 'A', 'B'), (ok: true, value: 'B'));
      // I changed it, they didn't: mine wins.
      expect(AssignmentMerge.field('A', 'C', 'A'), (ok: true, value: 'C'));
      // Both changed it to the same value.
      expect(AssignmentMerge.field('A', 'C', 'C'), (ok: true, value: 'C'));
      // Both changed it differently: no automatic merge.
      expect(AssignmentMerge.field('A', 'C', 'B').ok, isFalse);
    },
  );
}
