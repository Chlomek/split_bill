import 'dart:convert';
import 'dart:io';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:split_bill/features/receipt_scan/data/gemini_receipt_scanner.dart';
import 'package:split_bill/features/receipt_scan/data/receipt_scanner_service.dart';
import 'package:split_bill/features/receipt_scan/domain/receipt_scan_result.dart';

/// Stands in for the on-device reader, which needs a real phone.
class _FakeOnDevice implements ReceiptScannerService {
  int calls = 0;

  @override
  Future<ReceiptScanResult> scanReceipt(List<File> photos) async {
    calls++;
    return const ReceiptScanResult(
      items: [],
      scannerType: ReceiptScannerType.mlKit,
    );
  }
}

http.Response _ok() => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {
                'text': jsonEncode({
                  'total': 50,
                  'items': [
                    {'name': 'Pivo', 'quantity': 1, 'line_total': 50},
                  ],
                }),
              },
            ],
          },
        },
      ],
    }),
  ),
  200,
);

final _endpoint = Uri.parse('https://project.test/functions/v1/scan-receipt');

void main() {
  late File photo;

  setUpAll(() {
    dotenv.loadFromString(isOptional: true);
    photo = File('${Directory.systemTemp.createTempSync().path}/r.jpg')
      ..writeAsBytesSync([1, 2, 3]);
  });

  GeminiReceiptScanner scanner(
    List<http.Response> responses,
    List<String> requestedModels,
    _FakeOnDevice onDevice,
  ) {
    var i = 0;
    return GeminiReceiptScanner(
      accessToken: () => 'test-token',
      endpoint: _endpoint,
      models: const ['lite', 'lite', 'fallback'],
      retryDelays: const [Duration.zero],
      mlKitFallback: onDevice,
      httpClient: MockClient((request) async {
        // Through our Edge Function, never to Google with a key.
        expect(request.url, _endpoint);
        expect(request.headers['Authorization'], 'Bearer test-token');
        expect(request.headers.containsKey('x-goog-api-key'), isFalse);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body.containsKey('contents'), isFalse);
        expect(body['images'], isA<List>());
        requestedModels.add(body['model'] as String);
        return responses[i++];
      }),
    );
  }

  test('retries an overloaded model and succeeds on the second try', () async {
    final models = <String>[];
    final onDevice = _FakeOnDevice();
    final result = await scanner(
      [http.Response('{"error":{"code":503}}', 503), _ok()],
      models,
      onDevice,
    ).scanReceipt([photo]);

    expect(models, ['lite', 'lite']);
    expect(result.scannerType, ReceiptScannerType.aiVision);
    expect(result.items.single.name, 'Pivo');
    expect(onDevice.calls, 0);
  });

  test(
    'falls back to the second model, then to the phone, and says why',
    () async {
      final models = <String>[];
      final onDevice = _FakeOnDevice();
      final busy = http.Response('{"error":{"code":503}}', 503);
      final result = await scanner(
        [busy, busy, busy],
        models,
        onDevice,
      ).scanReceipt([photo]);

      expect(models, ['lite', 'lite', 'fallback']);
      expect(onDevice.calls, 1);
      expect(result.fallbackReason, AiFallbackReason.busy);
    },
  );

  test('does not retry an error that retrying cannot fix', () async {
    final models = <String>[];
    final onDevice = _FakeOnDevice();
    final result = await scanner(
      [http.Response('{"error":{"code":400}}', 400)],
      models,
      onDevice,
    ).scanReceipt([photo]);

    expect(models, ['lite']);
    expect(result.fallbackReason, AiFallbackReason.error);
  });

  test('an exhausted quota is reported as such, not as overload', () async {
    final models = <String>[];
    final onDevice = _FakeOnDevice();
    final quota = http.Response('{"error":{"code":429}}', 429);
    final result = await scanner(
      [quota, quota, quota],
      models,
      onDevice,
    ).scanReceipt([photo]);

    expect(models, ['lite', 'lite', 'fallback']);
    expect(result.fallbackReason, AiFallbackReason.quota);
  });

  test('several photos of one receipt go out in a single request', () async {
    final dir = Directory.systemTemp.createTempSync();
    final photos = [
      for (var i = 0; i < 3; i++)
        File('${dir.path}/part$i.jpg')..writeAsBytesSync([i, i, i]),
    ];
    final requests = <Map<String, dynamic>>[];
    final result = await GeminiReceiptScanner(
      accessToken: () => 'test-token',
      endpoint: _endpoint,
      models: const ['lite'],
      mlKitFallback: _FakeOnDevice(),
      httpClient: MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _ok();
      }),
    ).scanReceipt(photos);

    expect(requests, hasLength(1));
    expect(requests.single['images'], [
      base64Encode([0, 0, 0]),
      base64Encode([1, 1, 1]),
      base64Encode([2, 2, 2]),
    ]);
    expect(result.scannerType, ReceiptScannerType.aiVision);
  });

  test('reads on the phone when nobody is signed in', () async {
    final onDevice = _FakeOnDevice();
    final result = await GeminiReceiptScanner(
      accessToken: () => null,
      mlKitFallback: onDevice,
      httpClient: MockClient((_) async => fail('must not call the server')),
    ).scanReceipt([photo]);

    expect(onDevice.calls, 1);
    expect(result.fallbackReason, AiFallbackReason.noKey);
  });
}
