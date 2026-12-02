/// Model matching the "expenses" table in Supabase.
class Expense {
  final String id;
  final String groupId;
  final String paidByMemberId;
  final double totalAmount;
  final String title;
  final DateTime createdAt;

  /// How the expense was entered: 'ai', 'device' (on-device OCR) or null
  /// for a manual entry.
  final String? source;

  /// Who added the expense (Supabase user id), and who last changed it and
  /// when. Null for expenses saved only on the phone. [updatedAt] is the
  /// version the server checks when the expense is edited.
  final String? createdBy;
  final String? updatedBy;
  final DateTime? updatedAt;

  const Expense({
    required this.id,
    required this.groupId,
    required this.paidByMemberId,
    required this.totalAmount,
    required this.title,
    required this.createdAt,
    this.source,
    this.createdBy,
    this.updatedBy,
    this.updatedAt,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'group_id': groupId,
      'paid_by_member_id': paidByMemberId,
      'total_amount': totalAmount,
      'title': title,
      'created_at': createdAt.toIso8601String(),
      'source': source,
      'created_by': createdBy,
      'updated_by': updatedBy,
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  factory Expense.fromJson(Map<String, dynamic> json) {
    return Expense(
      id: json['id'] as String,
      groupId: json['group_id'] as String,
      paidByMemberId: json['paid_by_member_id'] as String,
      totalAmount: ((json['total_amount'] ?? 0) as num).toDouble(),
      title: json['title'] as String? ?? 'Expense',
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
      source: json['source'] as String?,
      createdBy: json['created_by'] as String?,
      updatedBy: json['updated_by'] as String?,
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'] as String)
          : null,
    );
  }
}
