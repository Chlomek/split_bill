import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/sync/outbox.dart';

import '../fakes/fake_backend_api.dart';

OutboxEntry expenseEntry(String id) => OutboxEntry(
  id: id,
  groupId: 'g1',
  kind: OutboxKind.expense,
  payload: {
    'expense': {'id': id, 'group_id': 'g1', 'title': 'Albert'},
    'items': <Object>[],
    'splits': <Object>[],
  },
);

void main() {
  late SharedPreferences prefs;
  late FakeBackendApi api;
  late List<Outbox> created;
  var sentCallbacks = 0;

  /// What the refresh after a successful send does; succeeds by default.
  late Future<void> Function() onSent;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    api = FakeBackendApi();
    created = [];
    sentCallbacks = 0;
    onSent = () async {};
  });

  tearDown(() {
    for (final outbox in created) {
      outbox.dispose();
    }
  });

  Outbox outbox() {
    final o = Outbox(
      prefs,
      api,
      // Never fire during a test.
      backoff: (_) => const Duration(hours: 1),
      onSent: () async {
        sentCallbacks++;
        await onSent();
      },
    );
    created.add(o);
    return o;
  }

  /// Puts entries into storage without sending them.
  Future<void> preload(List<OutboxEntry> entries) => prefs.setString(
    Outbox.storageKey,
    jsonEncode([for (final e in entries) e.toJson()]),
  );

  test('entries survive a restart', () async {
    api.fail('save_expense', BackendOffline());
    await outbox().add(expenseEntry('e1'));

    final restarted = outbox();
    expect(restarted.entries.single.id, 'e1');
    expect(restarted.entries.single.state, OutboxState.waiting);
  });

  test('offline keeps the entry waiting and stops', () async {
    await preload([expenseEntry('e1'), expenseEntry('e2')]);
    api.fail('save_expense', BackendOffline());

    final o = outbox();
    await o.flush();

    expect(api.callsOf('save_expense'), hasLength(1));
    expect(o.entries.map((e) => e.id), ['e1', 'e2']);
    expect(o.entries.every((e) => e.state == OutboxState.waiting), isTrue);
    expect(sentCallbacks, 0);
  });

  test('success removes the entry and refreshes', () async {
    final o = outbox();
    await o.add(expenseEntry('e1'));

    expect(o.entries, isEmpty);
    final call = api.callsOf('save_expense').single;
    expect(call['p_expense']['id'], 'e1');
    expect(call['p_expected_updated_at'], isNull);
    expect(sentCallbacks, 1);
  });

  test('a rejection marks failed and the next entry is still sent', () async {
    await preload([expenseEntry('e1'), expenseEntry('e2')]);
    api.fail('save_expense', BackendRejected('SB403', 'not a member'));

    final o = outbox();
    await o.flush();

    expect(api.callsOf('save_expense'), hasLength(2));
    expect(o.entries.single.id, 'e1');
    expect(o.entries.single.state, OutboxState.failed);
    expect(o.entries.single.error, 'Nepodařilo se uložit');
  });

  test('retrying after a lost response does not duplicate', () async {
    // The first send reached the server but the answer was lost.
    api.fail('save_expense', BackendOffline());
    final o = outbox();
    await o.add(expenseEntry('e1'));
    await o.flush();

    final sent = api.callsOf('save_expense');
    expect(sent, hasLength(2));
    expect(sent.map((c) => c['p_expense']['id']).toSet(), {'e1'});
    expect(sent.every((c) => c['p_expected_updated_at'] == null), isTrue);
    expect(o.entries, isEmpty);
  });

  test('discard removes a failed entry', () async {
    await preload([expenseEntry('e1')]);
    api.fail('save_expense', BackendRejected('SB403', 'no'));
    final o = outbox();
    await o.flush();

    await o.discard('e1');

    expect(o.entries, isEmpty);
    expect(outbox().entries, isEmpty);
  });

  test('retry sends a failed entry again', () async {
    await preload([expenseEntry('e1')]);
    api.fail('save_expense', BackendRejected('SB403', 'no'));
    final o = outbox();
    await o.flush();

    await o.retry('e1');

    expect(o.entries, isEmpty);
  });

  test('a settlement goes out as add_settlement', () async {
    final o = outbox();
    await o.add(
      const OutboxEntry(
        id: 's1',
        groupId: 'g1',
        kind: OutboxKind.settlement,
        payload: {
          'settlement': {'id': 's1', 'group_id': 'g1', 'amount': 50},
        },
      ),
    );

    expect(api.callsOf('add_settlement').single['p_settlement']['id'], 's1');
    expect(o.entries, isEmpty);
  });

  test('a failed refresh after a successful send is not an error', () async {
    onSent = () async => throw BackendRejected('PGRST', 'bad gateway');
    final o = outbox();

    await o.add(expenseEntry('e1'));

    expect(api.callsOf('save_expense'), hasLength(1));
    expect(o.entries.single.state, OutboxState.sent);
  });

  test('a sent entry stays until a refresh has fetched it', () async {
    onSent = () async => throw BackendOffline();
    final o = outbox();
    await o.add(expenseEntry('e1'));
    expect(o.entries.single.state, OutboxState.sent);

    // Survives a restart, and is not sent a second time.
    final restarted = outbox();
    expect(restarted.entries.single.state, OutboxState.sent);
    onSent = () async {};
    await restarted.flush();

    expect(api.callsOf('save_expense'), hasLength(1));
    expect(restarted.entries, isEmpty);
  });

  test('an entry added while a send is in flight is sent too', () async {
    final gate = Completer<void>();
    var first = true;
    api.handler = (function, params) {
      if (first) {
        first = false;
        return gate.future;
      }
      return null;
    };
    final o = outbox();
    final adding = o.add(expenseEntry('e1'));
    await Future<void>.delayed(Duration.zero);
    final second = o.add(expenseEntry('e2'));
    gate.complete();
    await adding;
    await second;

    expect(api.callsOf('save_expense').map((c) => c['p_expense']['id']), [
      'e1',
      'e2',
    ]);
    expect(o.entries, isEmpty);
  });

  test('changes are announced', () async {
    api.fail('save_expense', BackendOffline());
    final o = outbox();
    final seen = <int>[];
    final sub = o.changes.listen((entries) => seen.add(entries.length));

    await o.add(expenseEntry('e1'));
    await Future<void>.delayed(Duration.zero);

    expect(seen, contains(1));
    await sub.cancel();
  });

  test('paused: nothing is sent until resumed', () async {
    final o = outbox();
    await o.pause();
    await o.add(expenseEntry('e1'));
    expect(api.calls.where((c) => c.$1 == 'save_expense'), isEmpty);
    expect(o.entries.single.state, OutboxState.waiting);

    o.resume();
    await o.idle;
    expect(api.calls.where((c) => c.$1 == 'save_expense'), hasLength(1));
  });

  test('pause waits for a send in progress and stops the rest', () async {
    final first = Completer<Object?>();
    api.handler = (fn, _) => fn == 'save_expense' ? first.future : null;
    final o = outbox();
    await preload([expenseEntry('e1'), expenseEntry('e2')]);
    final restarted = outbox();
    final sending = restarted.flush();
    await Future<void>.delayed(Duration.zero);

    var paused = false;
    final pausing = restarted.pause().then((_) => paused = true);
    await Future<void>.delayed(Duration.zero);
    expect(paused, isFalse); // still waiting for the send in progress

    first.complete(null);
    await pausing;
    await sending;
    expect(
      api.calls.where((c) => c.$1 == 'save_expense'),
      hasLength(1), // e2 was not sent after the pause
    );
    expect(o.entries, isEmpty);
  });

  test(
    'a delete of something the server does not have counts as done',
    () async {
      api.fail('delete_expense', BackendRejected('SB404', 'expense not found'));
      final o = outbox();

      await o.add(
        const OutboxEntry(
          id: 'e1',
          groupId: 'g1',
          kind: OutboxKind.deleteExpense,
          payload: {},
        ),
      );

      expect(api.callsOf('delete_expense').single['p_expense_id'], 'e1');
      expect(o.entries, isEmpty);
    },
  );
}
