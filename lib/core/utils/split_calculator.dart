/// Turns an expense into per-member shares.
///
/// All arithmetic is done in minor units (haléře / cents) so the shares
/// always add up exactly to the expense total, with no floating point drift.
class SplitCalculator {
  SplitCalculator._();

  static int toMinor(double amount) => (amount * 100).round();

  static double fromMinor(int minor) => minor / 100.0;

  /// Splits [total] evenly between [memberIds]. Leftover minor units go to
  /// the first members in the list, one each.
  static Map<String, double> equalSplit(double total, List<String> memberIds) {
    final ids = memberIds.toSet().toList();
    if (ids.isEmpty) {
      throw ArgumentError('At least one member is required for a split.');
    }
    return _toAmounts(_divide(toMinor(total), ids));
  }

  /// Divides [total] into equal integer parts; the remainder is handed out
  /// one unit at a time from the start of [ids].
  static Map<String, int> _divide(int total, List<String> ids) {
    final base = (total / ids.length).floor();
    final remainder = total - base * ids.length;
    return {
      for (var i = 0; i < ids.length; i++)
        ids[i]: base + (i < remainder ? 1 : 0),
    };
  }

  static Map<String, double> _toAmounts(Map<String, int> minor) =>
      minor.map((id, value) => MapEntry(id, fromMinor(value)));
}
