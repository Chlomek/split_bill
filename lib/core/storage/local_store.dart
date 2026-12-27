import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/auth/domain/user_profile.dart';
import '../../features/expenses/domain/expense.dart';
import '../../features/expenses/domain/expense_item.dart';
import '../../features/expenses/domain/expense_split.dart';
import '../../features/groups/domain/group.dart';
import '../../features/groups/domain/group_event.dart';
import '../../features/groups/domain/group_member.dart';
import '../../features/settlements/domain/settlement.dart';

/// On-device persistence for all app data: one versioned JSON document
/// stored in shared preferences. The repositories read the in-memory lists;
/// whoever changes them calls [save] afterwards.
class LocalStore {
  static const String storageKey = 'split_bill_data';
  static const int schemaVersion = 1;

  final SharedPreferences _prefs;

  UserProfile? profile;
  final List<Group> groups = [];
  final List<GroupMember> members = [];
  final List<Expense> expenses = [];
  final List<ExpenseSplit> splits = [];
  final List<ExpenseItem> expenseItems = [];
  final List<Settlement> settlements = [];

  /// Notes in the groups' history, such as who unlinked whom.
  final List<GroupEvent> events = [];

  /// When the copy of the server's data was last refreshed.
  DateTime? lastSyncedAt;

  LocalStore(this._prefs) {
    _load();
  }

  void _load() {
    final raw = _prefs.getString(storageKey);
    if (raw == null) return;

    final Map<String, dynamic> doc;
    try {
      doc = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      // Unreadable document: start empty rather than crash on launch.
      return;
    }

    final synced = doc['last_synced_at'] as String?;
    lastSyncedAt = synced != null ? DateTime.tryParse(synced) : null;
    final profileJson = doc['profile'] as Map<String, dynamic>?;
    profile = profileJson != null ? UserProfile.fromJson(profileJson) : null;
    groups.addAll(_list(doc, 'groups', Group.fromJson));
    members.addAll(_list(doc, 'members', GroupMember.fromJson));
    expenses.addAll(_list(doc, 'expenses', Expense.fromJson));
    splits.addAll(_list(doc, 'splits', ExpenseSplit.fromJson));
    expenseItems.addAll(_list(doc, 'expense_items', ExpenseItem.fromJson));
    settlements.addAll(_list(doc, 'settlements', Settlement.fromJson));
    events.addAll(_list(doc, 'events', GroupEvent.fromJson));
  }

  static List<T> _list<T>(
    Map<String, dynamic> doc,
    String key,
    T Function(Map<String, dynamic>) fromJson,
  ) => [
    for (final e in doc[key] as List<dynamic>? ?? const [])
      fromJson(e as Map<String, dynamic>),
  ];

  /// Forgets everything about the previous account: groups, the profile and
  /// the sync time. Call [save] afterwards.
  void clearGroupData() {
    profile = null;
    lastSyncedAt = null;
    groups.clear();
    members.clear();
    expenses.clear();
    splits.clear();
    expenseItems.clear();
    settlements.clear();
    events.clear();
  }

  /// Replaces all group data with a `get_my_data` snapshot from the server.
  /// Keeps the profile. Call [save] afterwards.
  void replaceAll(Map<String, dynamic> snapshot) {
    // Round-trip through JSON so nested maps get the types fromJson expects.
    final doc = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;

    groups
      ..clear()
      ..addAll(_list(doc, 'groups', Group.fromJson));
    members
      ..clear()
      ..addAll(_list(doc, 'members', GroupMember.fromJson));
    expenses
      ..clear()
      ..addAll(_list(doc, 'expenses', Expense.fromJson));
    splits
      ..clear()
      ..addAll(_list(doc, 'expense_splits', ExpenseSplit.fromJson));
    expenseItems
      ..clear()
      ..addAll(_list(doc, 'expense_items', ExpenseItem.fromJson));
    settlements
      ..clear()
      ..addAll(_list(doc, 'settlements', Settlement.fromJson));
    events
      ..clear()
      ..addAll(_list(doc, 'events', GroupEvent.fromJson));
  }

  Future<void> save() async {
    final doc = {
      'version': schemaVersion,
      'last_synced_at': lastSyncedAt?.toIso8601String(),
      'profile': profile?.toJson(),
      'groups': groups.map((e) => e.toJson()).toList(),
      'members': members.map((e) => e.toJson()).toList(),
      'expenses': expenses.map((e) => e.toJson()).toList(),
      'splits': splits.map((e) => e.toJson()).toList(),
      'expense_items': expenseItems.map((e) => e.toJson()).toList(),
      'settlements': settlements.map((e) => e.toJson()).toList(),
      'events': events.map((e) => e.toJson()).toList(),
    };
    await _prefs.setString(storageKey, jsonEncode(doc));
  }
}

/// Overridden in `main()` with the instance loaded before the app starts.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider not overridden'),
);

final localStoreProvider = Provider<LocalStore>(
  (ref) => LocalStore(ref.watch(sharedPreferencesProvider)),
);
