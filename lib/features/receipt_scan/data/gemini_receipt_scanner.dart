import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/env.dart';
import '../domain/receipt_scan_result.dart';
import '../domain/scanned_receipt_item.dart';
import 'mlkit_receipt_scanner.dart';
import 'receipt_image_compressor.dart';
import 'receipt_scanner_service.dart';

/// Reads a receipt with Gemini through our `scan-receipt` Edge Function,
/// which holds the Gemini key and the instructions, so neither ships in the
/// app. Extracts line items, quantities, prices, taxes, and total.
/// Falls back to on-device ML Kit when not signed in, offline or overloaded.
class GeminiReceiptScanner implements ReceiptScannerService {
  final String? Function() _accessToken;
  final Uri? _endpoint;
  final String? _anonKey;
  final http.Client _httpClient;
  final ReceiptScannerService _mlKitFallback;
  final List<String>? _models;
  final List<Duration> _retryDelays;

  GeminiReceiptScanner({
    String? Function()? accessToken,
    Uri? endpoint,
    String? anonKey,
    http.Client? httpClient,
    ReceiptScannerService? mlKitFallback,
    List<String>? models,
    List<Duration> retryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 3),
      Duration(seconds: 6),
    ],
  }) : _accessToken = accessToken ?? _sessionToken,
       _endpoint = endpoint,
       _anonKey = anonKey,
       _httpClient = httpClient ?? http.Client(),
       _mlKitFallback = mlKitFallback ?? MlKitReceiptScanner(),
       _models = models,
       _retryDelays = retryDelays;

  /// The signed-in (anonymous) user's token; null before sign-in.
  static String? _sessionToken() {
    try {
      return Supabase.instance.client.auth.currentSession?.accessToken;
    } catch (_) {
      return null; // Supabase not initialised
    }
  }

  Uri get _url =>
      _endpoint ?? Uri.parse('${Env.supabaseUrl}/functions/v1/scan-receipt');

  /// After this long one request is abandoned (and retried, if attempts
  /// remain).
  /// A long receipt in several photos with ~100 lines takes 10-20 s; the
  /// fallback model thinks first and is slower.
  static const Duration requestTimeout = Duration(seconds: 60);

  /// Statuses that mean "overloaded or briefly unavailable, try again".
  static const Set<int> _retryable = {429, 500, 502, 503, 504};

  /// Models tried in turn, alternating: when Google's servers for one model
  /// are overloaded (HTTP 503) or its free quota is used up (HTTP 429), the
  /// other model runs on separate capacity and quota. The Edge Function
  /// maps "lite" and "fallback" to the actual Gemini models.
  List<String> get _attemptModels =>
      _models ?? const ['lite', 'fallback', 'lite', 'fallback'];

  Future<ReceiptScanResult> _fallback(
    List<File> photos,
    AiFallbackReason reason,
  ) async {
    final result = await _mlKitFallback.scanReceipt(photos);
    return result.withFallbackReason(reason);
  }

  @override
  ReceiptScannerType get type => ReceiptScannerType.aiVision;

  @override
  String get displayName => 'Gemini Flash';

  @override
  Future<ReceiptScanResult> scanReceipt(List<File> photos) async {
    final token = _accessToken();
    if (token == null || token.isEmpty) {
      // Not signed in yet: read the receipt on the phone.
      debugPrint('Receipt scan: not signed in, using on-device ML Kit.');
      return await _fallback(photos, AiFallbackReason.noKey);
    }

    try {
      final images = <String>[];
      for (final photo in photos) {
        final originalBytes = await photo.readAsBytes();
        final bytes = await ReceiptImageCompressor.compress(originalBytes);
        debugPrint(
          'Receipt scan: photo ${images.length + 1}/${photos.length}, '
          'uploading ${bytes.length ~/ 1024} kB '
          '(was ${originalBytes.length ~/ 1024} kB).',
        );
        images.add(base64Encode(bytes));
      }

      final models = _attemptModels;
      http.Response? response;
      var reason = AiFallbackReason.error;

      for (var attempt = 0; attempt < models.length; attempt++) {
        if (attempt > 0) {
          final wait = _retryDelays.isEmpty
              ? Duration.zero
              : _retryDelays[(attempt - 1).clamp(0, _retryDelays.length - 1)];
          await Future<void>.delayed(wait);
        }
        final model = models[attempt];
        try {
          final res = await _httpClient
              .post(
                _url,
                headers: {
                  'Content-Type': 'application/json',
                  'Authorization': 'Bearer $token',
                  'apikey': _anonKey ?? Env.supabaseAnonKey,
                },
                body: jsonEncode({'model': model, 'images': images}),
              )
              .timeout(requestTimeout);
          if (res.statusCode == 200) {
            response = res;
            break;
          }
          debugPrint(
            'Receipt scan: Gemini ($model) returned HTTP ${res.statusCode}: '
            '${res.body}',
          );
          if (res.statusCode == 429 && res.body.contains('daily_limit')) {
            // Our own per-user daily limit: trying again today won't help.
            reason = AiFallbackReason.quota;
            break;
          }
          if (!_retryable.contains(res.statusCode)) {
            reason = AiFallbackReason.error;
            break;
          }
          reason = res.statusCode == 429
              ? AiFallbackReason.quota
              : AiFallbackReason.busy;
        } on TimeoutException {
          debugPrint('Receipt scan: Gemini ($model) timed out.');
          reason = AiFallbackReason.busy;
        } on SocketException catch (e) {
          debugPrint('Receipt scan: no connection to Gemini: $e');
          reason = AiFallbackReason.offline;
          break;
        } on http.ClientException catch (e) {
          debugPrint('Receipt scan: no connection to Gemini: $e');
          reason = AiFallbackReason.offline;
          break;
        }
      }

      if (response == null) {
        debugPrint('Receipt scan: AI unavailable ($reason), using ML Kit.');
        return await _fallback(photos, reason);
      }

      final responseBody =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final candidates = responseBody['candidates'] as List<dynamic>?;
      if (candidates == null || candidates.isEmpty) {
        debugPrint(
          'Receipt scan: Gemini returned no candidates. Falling back to ML Kit.',
        );
        return await _fallback(photos, AiFallbackReason.error);
      }

      final content = candidates.first['content'] as Map<String, dynamic>;
      final parts = content['parts'] as List<dynamic>;
      // Newer models may return extra parts (e.g. thoughts) before the answer.
      final text = parts
          .cast<Map<String, dynamic>>()
          .where((part) => part['text'] is String && part['thought'] != true)
          .map((part) => part['text'] as String)
          .join();

      final parsedJson = jsonDecode(text) as Map<String, dynamic>;
      final rawItems = parsedJson['items'] as List<dynamic>? ?? [];

      final items = rawItems.map((item) {
        final itemMap = item as Map<String, dynamic>;
        final quantity = ((itemMap['quantity'] ?? 1) as num).toInt();
        final safeQuantity = quantity < 1 ? 1 : quantity;
        // The model reports the amount for the whole line; the app stores the
        // price of one piece, so that price * quantity equals the line total.
        final lineTotal = itemMap['line_total'] as num?;
        // A discount printed for this specific item is folded into its price,
        // so nobody has to assign the discount line separately.
        final discount = ((itemMap['discount'] ?? 0) as num).toDouble().abs();
        final unitPrice = lineTotal != null
            ? (lineTotal.toDouble() - discount) / safeQuantity
            : ((itemMap['price'] ?? 0) as num).toDouble();
        return ScannedReceiptItem(
          name: (itemMap['name'] ?? 'Položka').toString(),
          price: unitPrice,
          quantity: safeQuantity,
          discount: lineTotal != null ? discount : 0,
        );
      }).toList();

      return ReceiptScanResult(
        items: items,
        totalAmount: (parsedJson['total'] as num?)?.toDouble(),
        subtotal: (parsedJson['subtotal'] as num?)?.toDouble(),
        tax: (parsedJson['tax'] as num?)?.toDouble(),
        generalDiscount: (parsedJson['general_discount'] as num?)
            ?.toDouble()
            .abs(),
        currency: parsedJson['currency'] as String? ?? 'CZK',
        merchantName: parsedJson['merchant_name'] as String?,
        scannerType: ReceiptScannerType.aiVision,
        isAiProcessed: true,
      );
    } catch (error, stackTrace) {
      // In case of network failure or parsing error, fallback to ML Kit
      debugPrint('Receipt scan: Gemini request failed: $error\n$stackTrace');
      return await _fallback(photos, AiFallbackReason.error);
    }
  }
}
