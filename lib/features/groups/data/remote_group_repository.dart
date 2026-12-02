import 'package:uuid/uuid.dart';

import '../../../core/backend/backend_api.dart';
import '../../../core/backend/remote_write.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../../auth/domain/user_profile.dart';
import '../domain/group.dart';
import '../domain/group_member.dart';
import 'group_repository.dart';

/// Reads from the local copy; writes through the server's functions.
class RemoteGroupRepository extends LocalGroupRepository {
  final BackendApi _api;
  final SyncService _sync;
  final Uuid _ids = const Uuid();

  RemoteGroupRepository(this._api, this._sync, LocalStore store) : super(store);

  @override
  Future<Group> createGroup({
    required String name,
    required UserProfile creator,
    GroupType type = GroupType.other,
  }) async {
    final memberId = _ids.v4();
    final group = Group(
      id: _ids.v4(),
      name: name,
      inviteCode: generateInviteCode(),
      createdBy: creator.id,
      createdAt: DateTime.now(),
      type: type,
      createdByMemberId: memberId,
    );
    await writeThenRefresh(
      _sync,
      () => _api.rpc('create_group', {
        'p_group': group.toJson(),
        'p_member': {'id': memberId, 'display_name': creator.name},
      }),
    );
    return group;
  }

  @override
  Future<void> renameGroup(String groupId, String name) => writeThenRefresh(
    _sync,
    () => _api.rpc('rename_group', {'p_group_id': groupId, 'p_name': name}),
  );

  @override
  Future<void> deleteGroup(String groupId) => writeThenRefresh(
    _sync,
    () => _api.rpc('delete_group', {'p_group_id': groupId}),
  );

  @override
  Future<GroupMember> addVirtualMember({
    required String groupId,
    required String displayName,
  }) async {
    final member = GroupMember(
      id: _ids.v4(),
      groupId: groupId,
      displayName: displayName,
      isVirtual: true,
    );
    await writeThenRefresh(
      _sync,
      () => _api.rpc('add_virtual_member', {'p_member': member.toJson()}),
    );
    return member;
  }

  /// The server renames all memberships in `rename_me` (called when the
  /// profile name is saved); here the copy only needs to catch up.
  @override
  Future<void> renameUserMembers(String userId, String displayName) async {
    try {
      await _sync.refresh();
    } on BackendOffline {
      // Catches up on the next refresh.
    }
  }
}
