import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backend/backend_api.dart';
import '../backend/sync_service.dart';
import '../storage/local_store.dart';

/// deleteExpense / deleteSettlement: remove something the server may already
/// have (a create whose answer was lost); the entry's id is the target's id.
enum OutboxKind { expense, settlement, deleteExpense, deleteSettlement }

/// waiting: not on the server yet. failed: the server refused it.
/// sent: on the server, but the copy on the phone hasn't fetched it yet, so
/// it is still shown and counted from here.
enum OutboxState { waiting, failed, sent }

/// A new expense or settlement not yet confirmed by the server.
class OutboxEntry {
  /// The expense's or settlement's id.
  final String id;
  final String groupId;
  final OutboxKind kind;

  /// expense: {expense, items, splits}; settlement: {settlement} (JSON).
  final Map<String, dynamic> payload;
  final OutboxState state;

  /// Czech message shown with a failed entry.
  final String? error;

  const OutboxEntry({
    required this.id,
    required this.groupId,
    required this.kind,
    required this.payload,
    this.state = OutboxState.waiting,
    this.error,
  });

  OutboxEntry copyWith({OutboxState? state, String? error}) => OutboxEntry(
    id: id,
    groupId: groupId,
    kind: kind,
    payload: payload,
    state: state ?? this.state,
    error: error,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'group_id': groupId,
    'kind': kind.name,
    'payload': payload,
    'state': state.name,
    'error': error,
  };

  factory OutboxEntry.fromJson(Map<String, dynamic> json) => OutboxEntry(
    id: json['id'] as String,
    groupId: json['group_id'] as String,
    kind: OutboxKind.values.byName(json['kind'] as String),
    payload: Map<String, dynamic>.from(json['payload'] as Map),
    state: OutboxState.values.byName(json['state'] as String),
    error: json['error'] as String?,
  );
}

/// Keeps new expenses and settlements on the phone until the server has them,
/// so a receipt entered without signal (in the store) is never lost.
///
/// Sends in order. No signal: stops and tries again later with a growing
/// delay. Refused by the server: marks the entry failed, for the user to
/// retry or discard; nothing is dropped silently. Retrying a send is always
/// safe: the server ignores an expense or settlement it already has.
class Outbox {
  static const String storageKey = 'split_bill_outbox';
  static const String failedMessage = 'Nepodařilo se uložit';

  final SharedPreferences _prefs;
  final BackendApi _api;
  final Duration Function(int attempt) _backoff;
  final Future<void> Function()? _onSent;

  final List<OutboxEntry> _entries = [];
  final StreamController<List<OutboxEntry>> _changes =
      StreamController.broadcast();
  Future<void>? _flushing;

  /// Something was added or retried while a flush was running.
  bool _dirty = false;
  Timer? _timer;
  int _attempt = 0;

  Outbox(
    this._prefs,
    this._api, {
    Duration Function(int attempt)? backoff,
    Future<void> Function()? onSent,
  }) : _backoff = backoff ?? defaultBackoff,
       _onSent = onSent {
    final raw = _prefs.getString(storageKey);
    if (raw != null) {
      try {
        for (final e in jsonDecode(raw) as List) {
          _entries.add(
            OutboxEntry.fromJson(Map<String, dynamic>.from(e as Map)),
          );
        }
      } catch (_) {
        // Unreadable storage: keep the raw text, start with nothing.
      }
    }
  }

  /// 5 s, 15 s, 60 s, then every 60 s.
  static Duration defaultBackoff(int attempt) => switch (attempt) {
    0 => const Duration(seconds: 5),
    1 => const Duration(seconds: 15),
    _ => const Duration(seconds: 60),
  };

  List<OutboxEntry> get entries => List.unmodifiable(_entries);

  Stream<List<OutboxEntry>> get changes => _changes.stream;

  Future<void> add(OutboxEntry entry) async {
    _entries
      ..removeWhere((e) => e.id == entry.id)
      ..add(entry);
    await _persist();
    await flush();
  }

  /// Sends waiting entries in order. Only one flush runs at a time; one
  /// asked for while another runs makes that one go round again, so an
  /// entry added meanwhile is not left waiting.
  /// While paused nothing is sent (an account switch is in progress).
  bool _paused = false;

  /// Stops sending and waits for a send in progress to end.
  Future<void> pause() async {
    _paused = true;
    _timer?.cancel();
    await idle;
  }

  /// Sends what is waiting again.
  void resume() {
    _paused = false;
    flush();
  }

  Future<void> flush() {
    if (_paused) return Future.value();
    _dirty = true;
    return _flushing ??= _loop().whenComplete(() => _flushing = null);
  }

  /// Waits for a send in progress. Until it ends, whether the server has an
  /// entry is not known, so changing or discarding it could be lost.
  Future<void> get idle => _flushing ?? Future.value();

  Future<void> _loop() async {
    while (_dirty) {
      _dirty = false;
      await _flush();
    }
  }

  Future<void> _flush() async {
    _timer?.cancel();
    for (final entry in List.of(_entries)) {
      if (_paused) break;
      if (entry.state != OutboxState.waiting) continue;
      try {
        try {
          await _send(entry);
        } on BackendRejected catch (e) {
          // Deleting what the server never had is done already.
          final isDelete =
              entry.kind == OutboxKind.deleteExpense ||
              entry.kind == OutboxKind.deleteSettlement;
          if (!(isDelete && e.code == 'SB404')) rethrow;
        }
        _replace(entry.copyWith(state: OutboxState.sent));
        _attempt = 0;
      } on BackendOffline {
        _timer = Timer(_backoff(_attempt++), flush);
        _dirty = false;
        break;
      } on Exception {
        _replace(
          entry.copyWith(state: OutboxState.failed, error: failedMessage),
        );
      }
      await _persist();
    }
    final sent = {
      for (final e in _entries)
        if (e.state == OutboxState.sent) e.id,
    };
    if (sent.isEmpty) return;
    try {
      // This refresh started after the sends, so it brings them.
      await _onSent?.call();
    } on Exception {
      // Saved anyway; they stay shown from here until a refresh succeeds.
      return;
    }
    _entries.removeWhere(
      (e) => sent.contains(e.id) && e.state == OutboxState.sent,
    );
    await _persist();
  }

  Future<void> _send(OutboxEntry entry) => switch (entry.kind) {
    OutboxKind.expense => _api.rpc('save_expense', {
      'p_expense': entry.payload['expense'],
      'p_items': entry.payload['items'] ?? const [],
      'p_splits': entry.payload['splits'] ?? const [],
      'p_expected_updated_at': null,
    }),
    OutboxKind.settlement => _api.rpc('add_settlement', {
      'p_settlement': entry.payload['settlement'],
    }),
    OutboxKind.deleteExpense => _api.rpc('delete_expense', {
      'p_expense_id': entry.id,
      'p_expected_updated_at': null,
    }),
    OutboxKind.deleteSettlement => _api.rpc('delete_settlement', {
      'p_settlement_id': entry.id,
    }),
  };

  Future<void> retry(String id) async {
    final entry = _entries.where((e) => e.id == id).firstOrNull;
    if (entry == null) return;
    _replace(entry.copyWith(state: OutboxState.waiting));
    await _persist();
    await flush();
  }

  Future<void> discard(String id) async {
    _entries.removeWhere((e) => e.id == id);
    await _persist();
  }

  /// Drops every entry, sent or not. For when another account signs in on
  /// this phone: what the old account hadn't sent must not be sent as the
  /// new one.
  Future<void> clear() async {
    await idle;
    _timer?.cancel();
    _entries.clear();
    await _persist();
  }

  void dispose() {
    _timer?.cancel();
    _changes.close();
  }

  void _replace(OutboxEntry entry) {
    final i = _entries.indexWhere((e) => e.id == entry.id);
    if (i >= 0) _entries[i] = entry;
  }

  Future<void> _persist() async {
    await _prefs.setString(
      storageKey,
      jsonEncode([for (final e in _entries) e.toJson()]),
    );
    if (!_changes.isClosed) _changes.add(entries);
  }
}

final outboxProvider = Provider<Outbox>((ref) {
  final sync = ref.watch(syncServiceProvider);
  final outbox = Outbox(
    ref.watch(sharedPreferencesProvider),
    ref.watch(backendApiProvider),
    onSent: sync.refresh,
  );
  ref.onDispose(outbox.dispose);
  return outbox;
});
