import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/backend_api.dart';
import '../../../core/backend/remote_write.dart';
import '../../../core/backend/sync_service.dart';
import '../domain/group_member.dart';

/// What an invite code leads to, shown before joining.
class InvitePreview {
  final String groupId;
  final String groupName;

  /// Members without the app, one of whom may be the person joining.
  final List<GroupMember> placeholders;

  const InvitePreview({
    required this.groupId,
    required this.groupName,
    required this.placeholders,
  });
}

/// Joining groups by invite code, and handing a membership back so it can
/// be claimed again (a new or reset phone).
class InviteRepository {
  final BackendApi _api;
  final SyncService _sync;

  InviteRepository(this._api, this._sync);

  /// Codes are shown as ABCD-EFGH; the server stores ABCDEFGH.
  static String normalize(String code) =>
      code.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

  Future<InvitePreview> preview(String code) async {
    await _api.ensureSignedIn();
    final data = Map<String, dynamic>.from(
      await _api.rpc('preview_invite', {'p_code': normalize(code)}) as Map,
    );
    final groupId = data['group_id'] as String;
    return InvitePreview(
      groupId: groupId,
      groupName: data['group_name'] as String? ?? '',
      placeholders: [
        for (final p in data['placeholders'] as List? ?? const [])
          GroupMember(
            id: p['id'] as String,
            groupId: groupId,
            displayName: p['display_name'] as String? ?? '',
            isVirtual: true,
          ),
      ],
    );
  }

  /// Joins the group, as the placeholder [claimMemberId] or as a new member.
  /// Returns the group id.
  Future<String> join(String code, {String? claimMemberId}) async {
    await _api.ensureSignedIn();
    final groupId = await writeThenRefresh(
      _sync,
      () => _api.rpc('join_group', {
        'p_code': normalize(code),
        'p_claim_member_id': claimMemberId,
      }),
    );
    return groupId as String;
  }

  Future<void> unlink(String memberId) => writeThenRefresh(
    _sync,
    () => _api.rpc('unlink_member', {'p_member_id': memberId}),
  );
}

final inviteRepositoryProvider = Provider<InviteRepository>(
  (ref) => InviteRepository(
    ref.watch(backendApiProvider),
    ref.watch(syncServiceProvider),
  ),
);
