import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/app_update/application/app_update.dart';
import 'package:split_bill/features/app_update/presentation/update_banner.dart';
import 'package:split_bill/core/backend/backend_api.dart';

import '../fakes/fake_backend_api.dart';

void main() {
  late FakeBackendApi api;
  late String? opened;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String installed = '0.1.3',
    Object? latest,
    Map<String, Object> prefs = const {},
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final sp = await SharedPreferences.getInstance();
    api = FakeBackendApi();
    if (latest != null) api.respond('latest_app_release', latest);
    opened = null;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sp),
        backendApiProvider.overrideWithValue(api),
        installedVersionProvider.overrideWith(
          (ref) async => (name: installed, build: '4'),
        ),
        openDownloadProvider.overrideWithValue((url) async => opened = url),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(const SizedBox()); // drop any earlier state
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: UpdateBanner())),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    return container;
  }

  const release = {
    'version': '0.1.4',
    'url': 'https://example.com/rozdelto.apk',
    'notes': 'Přihlášení přes Google',
  };

  testWidgets('a newer version shows the banner, the download link opens', (
    tester,
  ) async {
    await pump(tester, latest: release);
    expect(find.textContaining('0.1.4'), findsOneWidget);
    expect(find.text('Přihlášení přes Google'), findsOneWidget);

    await tester.tap(find.text('Stáhnout'));
    await tester.pump();
    expect(opened, 'https://example.com/rozdelto.apk');
  });

  testWidgets('the same version shows nothing', (tester) async {
    await pump(tester, installed: '0.1.4', latest: release);
    expect(find.text('Stáhnout'), findsNothing);
  });

  testWidgets('no answer, or an error, shows nothing', (tester) async {
    await pump(tester); // the fake answers null
    expect(find.text('Stáhnout'), findsNothing);
  });

  testWidgets('Později hides that version, a newer one comes back', (
    tester,
  ) async {
    final container = await pump(tester, latest: release);
    await tester.tap(find.text('Později'));
    await tester.pump();
    expect(find.text('Stáhnout'), findsNothing);
    expect(
      container
          .read(sharedPreferencesProvider)
          .getString(UpdateBanner.dismissedKey),
      '0.1.4',
    );

    // Same version already dismissed: stays hidden after a restart.
    await pump(
      tester,
      latest: release,
      prefs: {UpdateBanner.dismissedKey: '0.1.4'},
    );
    expect(find.text('Stáhnout'), findsNothing);

    // A newer one is shown again.
    await pump(
      tester,
      latest: {...release, 'version': '0.1.5'},
      prefs: {UpdateBanner.dismissedKey: '0.1.4'},
    );
    expect(find.text('Stáhnout'), findsOneWidget);
  });
}
