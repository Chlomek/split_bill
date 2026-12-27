import 'dart:convert';

import 'package:split_bill/core/backend/backend_api.dart';

import 'fake_backend_api.dart';

/// A tiny stand-in for the Supabase functions, keeping data in memory, so
/// widget tests can drive the real screens end to end. One user; the rules
/// mirror supabase/migrations/*_functions.sql where tests depend on them.
class InMemoryBackend extends FakeBackendApi {
  final groups = <Map<String, dynamic>>[];
  final members = <Map<String, dynamic>>[];
  final expenses = <Map<String, dynamic>>[];
  final items = <Map<String, dynamic>>[];
  final splits = <Map<String, dynamic>>[];
  final settlements = <Map<String, dynamic>>[];
  final events = <Map<String, dynamic>>[];
  var _clock = DateTime.utc(2026, 12, 1);

  InMemoryBackend() {
    handler = _handle;
  }

  String _now() {
    _clock = _clock.add(const Duration(seconds: 1));
    return _clock.toIso8601String();
  }

  Map<String, dynamic> _copy(Object? json) =>
      jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

  Object? _handle(String function, Map<String, dynamic> p) {
    switch (function) {
      case 'rename_me':
        for (final m in members.where((m) => m['user_id'] == userId)) {
          m['display_name'] = p['p_display_name'];
        }
      case 'create_group':
        final group = _copy(p['p_group']);
        if (groups.any((g) => g['id'] == group['id'])) return null;
        groups.add({
          ...group,
          'created_by': userId,
          'created_by_member_id': p['p_member']['id'],
        });
        members.add({
          'id': p['p_member']['id'],
          'group_id': group['id'],
          'user_id': userId,
          'display_name': p['p_member']['display_name'],
          'is_virtual': false,
        });
      case 'rename_group':
        groups.firstWhere((g) => g['id'] == p['p_group_id'])['name'] =
            p['p_name'];
      case 'delete_group':
        final id = p['p_group_id'];
        groups.removeWhere((g) => g['id'] == id);
        members.removeWhere((m) => m['group_id'] == id);
        expenses.removeWhere((e) => e['group_id'] == id);
        settlements.removeWhere((s) => s['group_id'] == id);
      case 'add_virtual_member':
        final member = _copy(p['p_member']);
        if (!members.any((m) => m['id'] == member['id'])) members.add(member);
      case 'save_expense':
        return _saveExpense(p);
      case 'delete_expense':
        final e = expenses
            .where((e) => e['id'] == p['p_expense_id'])
            .firstOrNull;
        if (e == null) throw BackendRejected('SB404', 'not found');
        final expected = p['p_expected_updated_at'];
        if (expected != null &&
            DateTime.parse(expected as String) !=
                DateTime.parse(e['updated_at'] as String)) {
          throw BackendConflict();
        }
        e['deleted_at'] = _now();
      case 'add_settlement':
        final s = _copy(p['p_settlement']);
        if (!settlements.any((x) => x['id'] == s['id'])) {
          settlements.add({...s, 'created_by': userId});
        }
      case 'delete_settlement':
        final s = settlements
            .where((s) => s['id'] == p['p_settlement_id'])
            .firstOrNull;
        if (s == null) throw BackendRejected('SB404', 'not found');
        s['deleted_at'] = _now();
      case 'unlink_member':
        _unlink(p['p_member_id'] as String);
      case 'get_my_data':
        return _myData();
    }
    return null;
  }

  String _saveExpense(Map<String, dynamic> p) {
    final expense = _copy(p['p_expense']);
    final id = expense['id'];
    final existing = expenses.where((e) => e['id'] == id).firstOrNull;
    final expected = p['p_expected_updated_at'] as String?;
    if (expected == null) {
      if (existing != null) {
        // Mirrors save_expense: a retried create of our own, unedited
        // expense replaces its content; anything else changes nothing.
        if (existing['deleted_at'] != null ||
            existing['created_by'] != userId ||
            existing['updated_by'] != null) {
          return existing['updated_at'] as String;
        }
        existing
          ..addAll(expense)
          ..['created_by'] = existing['created_by']
          ..['updated_at'] = _now();
      } else {
        expenses.add({
          ...expense,
          'created_by': userId,
          'updated_at': _now(),
          'updated_by': null,
          'deleted_at': null,
        });
      }
    } else {
      if (existing == null) throw BackendRejected('SB404', 'not found');
      if (existing['deleted_at'] != null ||
          DateTime.parse(existing['updated_at'] as String) !=
              DateTime.parse(expected)) {
        throw BackendConflict();
      }
      existing
        ..addAll(expense)
        ..['created_by'] = existing['created_by']
        ..['updated_at'] = _now()
        ..['updated_by'] = userId;
    }
    items.removeWhere((i) => i['expense_id'] == id);
    splits.removeWhere((s) => s['expense_id'] == id);
    for (final i in p['p_items'] as List) {
      items.add({..._copy(i), 'expense_id': id});
    }
    for (final s in p['p_splits'] as List) {
      splits.add({..._copy(s), 'expense_id': id});
    }
    return expenses.firstWhere((e) => e['id'] == id)['updated_at'] as String;
  }

  /// Same rules as the server: only the creator, never the creator.
  void _unlink(String memberId) {
    final target = members.firstWhere((m) => m['id'] == memberId);
    final group = groups.firstWhere((g) => g['id'] == target['group_id']);
    final me = members.firstWhere(
      (m) => m['group_id'] == group['id'] && m['user_id'] == userId,
    )['id'];
    final creator = group['created_by_member_id'];
    if (me != creator || memberId == creator) {
      throw BackendRejected('SB403', 'only the creator');
    }
    if (target['user_id'] == null) return;
    target
      ..['user_id'] = null
      ..['is_virtual'] = true;
    events.add({
      'id': 'ev${events.length + 1}',
      'group_id': group['id'],
      'kind': 'unlink',
      'actor_member_id': me,
      'target_member_id': memberId,
      'created_at': _now(),
    });
  }

  Map<String, dynamic> _myData() {
    final mine = {
      for (final m in members)
        if (m['user_id'] == userId) m['group_id'],
    };
    final live = expenses
        .where((e) => mine.contains(e['group_id']) && e['deleted_at'] == null)
        .toList();
    final liveIds = live.map((e) => e['id']).toSet();
    return _copy({
      'groups': groups.where((g) => mine.contains(g['id'])).toList(),
      'members': members.where((m) => mine.contains(m['group_id'])).toList(),
      'expenses': live,
      'expense_items': items
          .where((i) => liveIds.contains(i['expense_id']))
          .toList(),
      'expense_splits': splits
          .where((s) => liveIds.contains(s['expense_id']))
          .toList(),
      'settlements': settlements
          .where((s) => mine.contains(s['group_id']) && s['deleted_at'] == null)
          .toList(),
      'events': events.where((e) => mine.contains(e['group_id'])).toList(),
    });
  }
}
