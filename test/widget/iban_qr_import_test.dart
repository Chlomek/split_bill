import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_bill/core/services/qr_import_service.dart';
import 'package:split_bill/core/storage/local_store.dart';
import 'package:split_bill/features/auth/presentation/iban_setup_sheet.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    required Future<String?> Function() pick,
    required Future<List<String>> Function(String path) read,
  }) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          qrImagePickerProvider.overrideWithValue(pick),
          qrReaderProvider.overrideWithValue(read),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showIbanSetupSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField).first).controller!.text;

  Future<void> importQr(WidgetTester tester) async {
    await tester.tap(find.text('Načíst z QR kódu'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  testWidgets('a QR image fills in the IBAN', (tester) async {
    await open(
      tester,
      pick: () async => 'qr.png',
      read: (_) async => ['SPD*1.0*ACC:CZ6508000000192000145399*AM:10*CC:CZK'],
    );
    await importQr(tester);

    expect(fieldText(tester), 'CZ65 0800 0000 1920 0014 5399');
    expect(find.textContaining('nenašel'), findsNothing);
  });

  testWidgets('a QR without an account says so and fills nothing', (
    tester,
  ) async {
    await open(
      tester,
      pick: () async => 'qr.png',
      read: (_) async => ['https://example.com/menu'],
    );
    await importQr(tester);

    expect(find.textContaining('nenašel'), findsOneWidget);
    expect(fieldText(tester), isEmpty);
  });

  testWidgets('an image with no QR code says so', (tester) async {
    await open(tester, pick: () async => 'photo.png', read: (_) async => []);
    await importQr(tester);
    expect(find.textContaining('nenašel'), findsOneWidget);
  });

  testWidgets('closing the picker changes nothing', (tester) async {
    await open(tester, pick: () async => null, read: (_) async => ['x']);
    await importQr(tester);
    expect(find.textContaining('nenašel'), findsNothing);
  });

  testWidgets('the first code with an account wins', (tester) async {
    await open(
      tester,
      pick: () async => 'qr.png',
      read: (_) async => [
        'https://bank.example',
        'SPD*1.0*ACC:CZ6508000000192000145399',
      ],
    );
    await importQr(tester);
    expect(fieldText(tester), 'CZ65 0800 0000 1920 0014 5399');
  });
}
