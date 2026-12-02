/// Model matching the "group_events" table: something done to the group that
/// every member should be able to see later. For now only "unlink": the
/// creator unlinked a member from their phone.
class GroupEvent {
  final String id;
  final String groupId;
  final String kind;
  final String actorMemberId;
  final String targetMemberId;
  final DateTime createdAt;

  const GroupEvent({
    required this.id,
    required this.groupId,
    required this.kind,
    required this.actorMemberId,
    required this.targetMemberId,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'group_id': groupId,
    'kind': kind,
    'actor_member_id': actorMemberId,
    'target_member_id': targetMemberId,
    'created_at': createdAt.toIso8601String(),
  };

  factory GroupEvent.fromJson(Map<String, dynamic> json) => GroupEvent(
    id: json['id'] as String,
    groupId: json['group_id'] as String,
    kind: json['kind'] as String,
    actorMemberId: json['actor_member_id'] as String,
    targetMemberId: json['target_member_id'] as String,
    createdAt: DateTime.parse(json['created_at'] as String),
  );
}
