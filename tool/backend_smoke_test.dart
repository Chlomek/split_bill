// Checks the Supabase backend's access rules and write functions against the
// real project, as two (or three) separate anonymous users.
//
//   dart run tool/backend_smoke_test.dart
//
// Reads SUPABASE_URL and SUPABASE_ANON_KEY from app.env. Exits with code 1 if
// any check fails. Deletes the test group it creates.
import 'dart:io';
import 'dart:math';

import 'package:supabase/supabase.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();
var _failures = 0;

Map<String, String> _readEnv() {
  final env = <String, String>{};
  for (final line in File('app.env').readAsLinesSync()) {
    final i = line.indexOf('=');
    if (line.trimLeft().startsWith('#') || i < 0) continue;
    env[line.substring(0, i).trim()] = line.substring(i + 1).trim();
  }
  return env;
}

Future<SupabaseClient> _anonymousClient(Map<String, String> env) async {
  final client = SupabaseClient(
    env['SUPABASE_URL']!,
    env['SUPABASE_ANON_KEY']!,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  await client.auth.signInAnonymously();
  return client;
}

Future<void> check(String name, Future<void> Function() body) async {
  try {
    await body();
    stdout.writeln('OK   $name');
  } catch (e) {
    _failures++;
    stdout.writeln('FAIL $name: $e');
  }
}

void expectThat(bool condition, String what) {
  if (!condition) throw StateError(what);
}

/// Runs [call] and requires it to fail with the Postgres error [code].
Future<void> expectError(String code, Future<Object?> Function() call) async {
  try {
    await call();
  } on PostgrestException catch (e) {
    if (e.code == code) return;
    throw StateError('expected $code, got ${e.code}: ${e.message}');
  }
  throw StateError('expected $code, but the call succeeded');
}

String _inviteCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final r = Random.secure();
  return List.generate(8, (_) => alphabet[r.nextInt(alphabet.length)]).join();
}

Future<Map<String, dynamic>> _myData(SupabaseClient c) async =>
    Map<String, dynamic>.from(await c.rpc('get_my_data') as Map);

Map<String, dynamic> _expense(String id, String groupId, String payerId) => {
  'id': id,
  'group_id': groupId,
  'paid_by_member_id': payerId,
  'total_amount': 120.5,
  'title': 'Smoke test nákup',
  'source': 'manual',
  'created_at': DateTime.now().toUtc().toIso8601String(),
};

Future<void> main() async {
  final env = _readEnv();
  final a = await _anonymousClient(env);
  final b = await _anonymousClient(env);
  final c = await _anonymousClient(env);
  await a.rpc('rename_me', params: {'p_display_name': 'Alice'});
  await b.rpc('rename_me', params: {'p_display_name': 'Bob'});
  await c.rpc('rename_me', params: {'p_display_name': 'Cyril'});

  final groupId = _uuid.v4();
  final aliceMemberId = _uuid.v4();
  final honzaId = _uuid.v4();
  final code = _inviteCode();
  await a.rpc(
    'create_group',
    params: {
      'p_group': {
        'id': groupId,
        'name': 'Smoke test',
        'invite_code': code,
        'type': 'other',
      },
      'p_member': {'id': aliceMemberId, 'display_name': 'Alice'},
    },
  );

  try {
    await check('outsider_cannot_read', () async {
      for (final table in ['groups', 'expenses', 'group_members']) {
        try {
          final rows = await b.from(table).select().eq('group_id', groupId);
          expectThat((rows as List).isEmpty, '$table returned rows');
        } on PostgrestException {
          // Permission denied is just as good.
        }
      }
      final data = await _myData(b);
      expectThat((data['groups'] as List).isEmpty, 'get_my_data leaked');
    });

    await check('outsider_cannot_write', () async {
      await expectError(
        'SB403',
        () => b.rpc(
          'save_expense',
          params: {
            'p_expense': _expense(_uuid.v4(), groupId, aliceMemberId),
            'p_items': [],
            'p_splits': [],
            'p_expected_updated_at': null,
          },
        ),
      );
      await expectError(
        'SB403',
        () => b.rpc(
          'add_settlement',
          params: {
            'p_settlement': {
              'id': _uuid.v4(),
              'group_id': groupId,
              'from_member_id': aliceMemberId,
              'to_member_id': aliceMemberId,
              'amount': 10,
            },
          },
        ),
      );
    });

    await check('direct_insert_blocked', () async {
      try {
        await a
            .from('expenses')
            .insert(_expense(_uuid.v4(), groupId, aliceMemberId));
      } on PostgrestException {
        return;
      }
      throw StateError('direct insert succeeded');
    });

    final expenseId = _uuid.v4();
    Map<String, Object?> saveParams(
      String? expected, {
      double total = 120.5,
    }) => {
      'p_expense': {
        ..._expense(expenseId, groupId, aliceMemberId),
        'total_amount': total,
      },
      'p_items': [
        {
          'id': _uuid.v4(),
          'name': 'Rohlík',
          'quantity': 2,
          'line_total': total,
          'discount': 0,
          'everyone': true,
          'rest_to_everyone': false,
          'pieces': {aliceMemberId: 2},
        },
      ],
      'p_splits': [
        {'id': _uuid.v4(), 'member_id': aliceMemberId, 'amount_owed': total},
      ],
      'p_expected_updated_at': expected,
    };

    await check('create_retry_no_duplicate', () async {
      await a.rpc('save_expense', params: saveParams(null));
      await a.rpc('save_expense', params: saveParams(null));
      final expenses = (await _myData(a))['expenses'] as List;
      expectThat(
        expenses.where((e) => e['id'] == expenseId).length == 1,
        'expected exactly one expense, got ${expenses.length}',
      );
    });

    await check('stale_edit_conflict', () async {
      final current = ((await _myData(a))['expenses'] as List).firstWhere(
        (e) => e['id'] == expenseId,
      );
      final seen = current['updated_at'] as String;
      await a.rpc('save_expense', params: saveParams(seen, total: 99));
      final edited = ((await _myData(a))['expenses'] as List).firstWhere(
        (e) => e['id'] == expenseId,
      );
      expectThat((edited['total_amount'] as num) == 99, 'edit not applied');
      expectThat(
        edited['updated_by'] == a.auth.currentUser!.id,
        'no updated_by',
      );
      final revisions = await a.rpc(
        'expense_revision_count',
        params: {'p_expense_id': expenseId},
      );
      expectThat(revisions == 1, 'expected 1 revision, got $revisions');
      await expectError(
        'SB409',
        () => a.rpc('save_expense', params: saveParams(seen, total: 50)),
      );
    });

    await check('retry_cannot_resurrect', () async {
      final current = ((await _myData(a))['expenses'] as List).firstWhere(
        (e) => e['id'] == expenseId,
      );
      await a.rpc(
        'delete_expense',
        params: {
          'p_expense_id': expenseId,
          'p_expected_updated_at': current['updated_at'],
        },
      );
      await a.rpc('save_expense', params: saveParams(null));
      final expenses = (await _myData(a))['expenses'] as List;
      expectThat(
        expenses.every((e) => e['id'] != expenseId),
        'deleted expense came back',
      );
    });

    await check('join_and_claim', () async {
      await a.rpc(
        'add_virtual_member',
        params: {
          'p_member': {
            'id': honzaId,
            'group_id': groupId,
            'display_name': 'Honza',
          },
        },
      );
      final preview = Map<String, dynamic>.from(
        await b.rpc('preview_invite', params: {'p_code': code.toLowerCase()})
            as Map,
      );
      final placeholders = preview['placeholders'] as List;
      expectThat(
        placeholders.any((p) => p['id'] == honzaId),
        'Honza not in preview',
      );
      final joined = await b.rpc(
        'join_group',
        params: {'p_code': code, 'p_claim_member_id': honzaId},
      );
      expectThat(joined == groupId, 'join returned $joined');
      final members = (await _myData(b))['members'] as List;
      final honza = members.firstWhere((m) => m['id'] == honzaId);
      expectThat(honza['user_id'] == b.auth.currentUser!.id, 'not claimed');
      await expectError(
        'SB409',
        () => c.rpc(
          'join_group',
          params: {'p_code': code, 'p_claim_member_id': honzaId},
        ),
      );
    });

    await check('unlink_then_reclaim', () async {
      await a.rpc('unlink_member', params: {'p_member_id': honzaId});
      final lost = await _myData(b);
      expectThat((lost['groups'] as List).isEmpty, 'still sees the group');
      await b.rpc(
        'join_group',
        params: {'p_code': code, 'p_claim_member_id': honzaId},
      );
      final back = await _myData(b);
      expectThat((back['groups'] as List).length == 1, 'did not get back in');
    });

    await check('only_creator_unlinks_and_it_is_noted', () async {
      // Cyril joins as a new member; Bob (not the creator) may not unlink him.
      await c.rpc(
        'join_group',
        params: {'p_code': code, 'p_claim_member_id': null},
      );
      final members = (await _myData(a))['members'] as List;
      final cyrilId =
          members.firstWhere(
                (m) => m['user_id'] == c.auth.currentUser!.id,
              )['id']
              as String;
      await expectError(
        'SB403',
        () => b.rpc('unlink_member', params: {'p_member_id': cyrilId}),
      );
      // Nobody can unlink the creator.
      await expectError(
        'SB403',
        () => b.rpc('unlink_member', params: {'p_member_id': aliceMemberId}),
      );
      // The creator can, and everyone sees a note about it.
      await a.rpc('unlink_member', params: {'p_member_id': cyrilId});
      final events = (await _myData(b))['events'] as List? ?? const [];
      final note = events.where(
        (e) =>
            e['kind'] == 'unlink' &&
            e['target_member_id'] == cyrilId &&
            e['actor_member_id'] == aliceMemberId,
      );
      expectThat(note.length == 1, 'no unlink note in the history');
    });

    await check('unknown_invite_code', () async {
      await expectError(
        'SB404',
        () => b.rpc('preview_invite', params: {'p_code': 'ZZZZZZZZ'}),
      );
    });

    await check('import_cannot_touch_shared_group', () async {
      // Bob is a member by now. A friend's expense, then Bob "imports" the
      // shared group with an extra split on it.
      final bobGroups = ((await _myData(b))['groups'] as List).map(
        (g) => g['id'],
      );
      expectThat(bobGroups.contains(groupId), 'Bob is not a member');
      final friendsExpense = _uuid.v4();
      await a.rpc(
        'save_expense',
        params: {
          'p_expense': _expense(friendsExpense, groupId, aliceMemberId),
          'p_items': const [],
          'p_splits': [
            {
              'id': _uuid.v4(),
              'member_id': aliceMemberId,
              'amount_owed': 120.5,
            },
          ],
          'p_expected_updated_at': null,
        },
      );
      await b.rpc(
        'import_local_data',
        params: {
          'p_data': {
            'groups': [
              {'id': groupId, 'name': 'Smoke test', 'invite_code': code},
            ],
            'expense_splits': [
              {
                'id': _uuid.v4(),
                'expense_id': friendsExpense,
                'member_id': aliceMemberId,
                'amount_owed': 500,
              },
            ],
          },
        },
      );
      final splits = ((await _myData(a))['expense_splits'] as List).where(
        (s) => s['expense_id'] == friendsExpense,
      );
      expectThat(
        splits.length == 1,
        'import added ${splits.length - 1} split(s)',
      );
    });

    await check('import_cannot_point_into_other_groups', () async {
      // Cyril's own new group, with an expense paid by Alice's member.
      final ownGroup = _uuid.v4();
      final ownMember = _uuid.v4();
      await c.rpc(
        'import_local_data',
        params: {
          'p_data': {
            'groups': [
              {
                'id': ownGroup,
                'name': 'Moje',
                'invite_code': _inviteCode(),
                'created_by_member_id': ownMember,
              },
            ],
            'members': [
              {
                'id': ownMember,
                'group_id': ownGroup,
                'user_id': c.auth.currentUser!.id,
                'display_name': 'Cyril',
              },
            ],
            'expenses': [_expense(_uuid.v4(), ownGroup, aliceMemberId)],
          },
        },
      );
      final data = await _myData(c);
      try {
        expectThat(
          (data['expenses'] as List).isEmpty,
          'imported an expense paid by another group\'s member',
        );
      } finally {
        await c.rpc('delete_group', params: {'p_group_id': ownGroup});
      }
    });

    await check('only_creator_deletes', () async {
      await expectError(
        'SB403',
        () => b.rpc('delete_group', params: {'p_group_id': groupId}),
      );
      await a.rpc('delete_group', params: {'p_group_id': groupId});
      final data = await _myData(a);
      expectThat((data['groups'] as List).isEmpty, 'group not deleted');
    });
  } finally {
    // Clean up even when checks failed half-way.
    try {
      await a.rpc('delete_group', params: {'p_group_id': groupId});
    } catch (_) {}
    for (final client in [a, b, c]) {
      await client.auth.signOut();
      await client.dispose();
    }
  }

  stdout.writeln(_failures == 0 ? 'ALL OK' : '$_failures FAILED');
  exit(_failures == 0 ? 0 : 1);
}
