/// What a group is for; picks its icon and tint.
enum GroupType { trip, home, night, other }

/// Model matching the "groups" table in Supabase.
class Group {
  final String id;
  final String name;
  final String inviteCode;
  final String createdBy;
  final DateTime createdAt;
  final GroupType type;

  /// The creator's membership; only it may delete the group.
  final String? createdByMemberId;

  const Group({
    required this.id,
    required this.name,
    required this.inviteCode,
    required this.createdBy,
    required this.createdAt,
    this.type = GroupType.other,
    this.createdByMemberId,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'invite_code': inviteCode,
      'created_by': createdBy,
      'created_at': createdAt.toIso8601String(),
      'type': type.name,
      'created_by_member_id': createdByMemberId,
    };
  }

  factory Group.fromJson(Map<String, dynamic> json) {
    return Group(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Group',
      inviteCode: json['invite_code'] as String? ?? '',
      createdBy: json['created_by'] as String? ?? '',
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
      type: GroupType.values.firstWhere(
        (t) => t.name == json['type'],
        orElse: () => GroupType.other,
      ),
      createdByMemberId: json['created_by_member_id'] as String?,
    );
  }
}
