import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/backend/backend_api.dart';
import 'package:split_bill/core/backend/sync_service.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/groups/application/group_actions.dart';
import 'package:split_bill/features/groups/application/group_providers.dart';
import 'package:split_bill/features/groups/data/invite_repository.dart';
import 'package:split_bill/features/groups/presentation/group_detail_screen.dart';

import '../fakes/in_memory_backend.dart';

/// A group made by this phone's user, with Pepa and Lída joined from their
/// own phones.
Future<(ProviderContainer, InMemoryBackend, String)> _setUp(
  WidgetTester tester,
) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final backend = InMemoryBackend();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      backendApiProvider.overrideWithValue(backend),
    ],
  );
  addTearDown(container.dispose);
  final actions = container.read(groupActionsProvider);
  final group = (await tester.runAsync(() async {
    await actions.saveProfile(name: 'Kája');
    return actions.createGroup('Nákupy', otherMembers: ['Pepa', 'Lída']);
  }))!;
  for (final m in backend.members.where((m) => m['user_id'] == null)) {
    m
      ..['user_id'] = 'user-${m['display_name']}'
      ..['is_virtual'] = false;
  }
  return (container, backend, group.id);
}

Future<void> _show(
  WidgetTester tester,
  ProviderContainer container,
  String groupId,
) async {
  await tester.runAsync(() async {
    await container.read(syncServiceProvider).refresh();
    container.invalidate(groupDetailProvider);
    await container.read(groupDetailProvider(groupId).future);
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: GroupDetailScreen(groupId: groupId)),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('the creator can unlink a member, and the group sees a note', (
    tester,
  ) async {
    final (container, backend, groupId) = await _setUp(tester);
    await _show(tester, container, groupId);

    expect(find.byTooltip('Možnosti člena'), findsNWidgets(2));

    final pepa =
        backend.members.firstWhere((m) => m['display_name'] == 'Pepa')['id']
            as String;
    await tester.runAsync(
      () => container.read(inviteRepositoryProvider).unlink(pepa),
    );
    container.invalidate(groupDetailProvider);
    // The screen reloads while showing: let it run between frames.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(find.text('Pepa · odpojen(a) od telefonu'), findsOneWidget);
    expect(find.textContaining('Odpojil(a): ty'), findsOneWidget);
    // Pepa has no phone now; only Lída can still be unlinked.
    expect(find.byTooltip('Možnosti člena'), findsOneWidget);
  });

  testWidgets('a member who did not create the group cannot unlink', (
    tester,
  ) async {
    final (container, backend, groupId) = await _setUp(tester);
    final pepa = backend.members.firstWhere(
      (m) => m['display_name'] == 'Pepa',
    )['id'];
    backend.groups.single['created_by_member_id'] = pepa;
    await _show(tester, container, groupId);

    // Lída is linked and not the creator, yet only Pepa may unlink her.
    expect(find.text('Lída'), findsWidgets);
    expect(find.byTooltip('Možnosti člena'), findsNothing);
  });
}
