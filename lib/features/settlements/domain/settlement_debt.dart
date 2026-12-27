/// Represents a simplified direct settlement transaction between two group members.
class SettlementDebt {
  final String fromMemberId;
  final String toMemberId;
  final double amount;
  final String currency;

  const SettlementDebt({
    required this.fromMemberId,
    required this.toMemberId,
    required this.amount,
    this.currency = 'CZK',
  });
}
