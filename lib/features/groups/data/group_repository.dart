import 'dart:math';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/backend/remote_write.dart';
import '../../../core/backend/sync_service.dart';
import '../../../core/storage/local_store.dart';
import '../../auth/domain/user_profile.dart';
import '../domain/group.dart';
import '../domain/group_member.dart';

/// Groups and their members: reads from the local copy, writes through the
/// server's functions.
class GroupRepository {
  final BackendApi _api;
  final SyncService _sync;
  final LocalStore _store;
  final Uuid _uuid = const Uuid();

  GroupRepository(this._api, this._sync, this._store);

  Future<List<Group>> getGroups() async => List.unmodifiable(_store.groups);

  Future<Group?> getGroup(String groupId) async =>
      _store.groups.where((g) => g.id == groupId).firstOrNull;

  Future<List<GroupMember>> getMembers(String groupId) async =>
      _store.members.where((m) => m.groupId == groupId).toList();

  /// Creates a group and adds [creator] as its first member.
  Future<Group> createGroup({
    required String name,
    required UserProfile creator,
    GroupType type = GroupType.other,
  }) async {
    final memberId = _uuid.v4();
    final group = Group(
      id: _uuid.v4(),
      name: name,
      inviteCode: _generateInviteCode(),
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

  Future<void> renameGroup(String groupId, String name) => writeThenRefresh(
    _sync,
    () => _api.rpc('rename_group', {'p_group_id': groupId, 'p_name': name}),
  );

  /// Deletes the group with all its members, expenses and settlements.
  Future<void> deleteGroup(String groupId) => writeThenRefresh(
    _sync,
    () => _api.rpc('delete_group', {'p_group_id': groupId}),
  );

  /// Adds a member who has no account yet (`is_virtual = true`).
  Future<GroupMember> addVirtualMember({
    required String groupId,
    required String displayName,
  }) async {
    final member = GroupMember(
      id: _uuid.v4(),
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
}

/// Short invite code without look-alike characters (0/O, 1/I).
String _generateInviteCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final random = Random.secure();
  return List.generate(
    8,
    (_) => alphabet[random.nextInt(alphabet.length)],
  ).join();
}

final groupRepositoryProvider = Provider<GroupRepository>(
  (ref) => GroupRepository(
    ref.watch(backendApiProvider),
    ref.watch(syncServiceProvider),
    ref.watch(localStoreProvider),
  ),
);
