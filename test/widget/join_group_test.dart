import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/features/auth/domain/user_profile.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';
import 'package:split_bill/features/groups/data/invite_repository.dart';
import 'package:split_bill/features/groups/domain/group_member.dart';
import 'package:split_bill/features/groups/presentation/join_group_screen.dart';

class _FakeInvites implements InviteRepository {
  bool unknown = false;
  String? joinedCode;
  String? claimed;

  @override
  Future<InvitePreview> preview(String code) async {
    if (unknown) throw BackendRejected('SB404', 'invite code not found');
    return const InvitePreview(
      groupId: 'g1',
      groupName: 'Nákupy',
      placeholders: [
        GroupMember(
          id: 'm-honza',
          groupId: 'g1',
          displayName: 'Honza',
          isVirtual: true,
        ),
      ],
    );
  }

  @override
  Future<String> join(String code, {String? claimMemberId}) async {
    joinedCode = code;
    claimed = claimMemberId;
    return 'g1';
  }

  @override
  Future<void> unlink(String memberId) async {}
}

Future<void> _pump(WidgetTester tester, _FakeInvites invites) async {
  final router = GoRouter(
    initialLocation: '/invite/ABCD-EFGH',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(body: Text('home')),
        routes: [
          GoRoute(
            path: 'invite/:code',
            builder: (_, state) =>
                JoinGroupScreen(code: state.pathParameters['code']!),
          ),
          GoRoute(
            path: 'group/:id',
            builder: (_, state) =>
                Scaffold(body: Text('group ${state.pathParameters['id']}')),
          ),
        ],
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        inviteRepositoryProvider.overrideWithValue(invites),
        profileProvider.overrideWith(
          (ref) async => UserProfile(
            id: 'u1',
            email: '',
            name: 'Kája',
            createdAt: DateTime(2026),
          ),
        ),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows placeholders and claims the tapped one', (tester) async {
    final invites = _FakeInvites();
    await _pump(tester, invites);

    expect(find.text('Nákupy'), findsOneWidget);
    await tester.tap(find.text('Jsem Honza'));
    await tester.pumpAndSettle();

    expect(invites.claimed, 'm-honza');
    expect(find.text('group g1'), findsOneWidget);
  });

  testWidgets('joins as new member', (tester) async {
    final invites = _FakeInvites();
    await _pump(tester, invites);

    await tester.tap(find.text('Připojit se jako nový člen'));
    await tester.pumpAndSettle();

    expect(invites.joinedCode, 'ABCD-EFGH');
    expect(invites.claimed, isNull);
    expect(find.text('group g1'), findsOneWidget);
  });

  testWidgets('unknown code shows the invalid message', (tester) async {
    final invites = _FakeInvites()..unknown = true;
    await _pump(tester, invites);

    expect(find.text('Pozvánka neplatí. Zkontroluj kód.'), findsOneWidget);
    expect(invites.joinedCode, isNull);
  });
}
