/// Route paths used across Split Bill navigation.
class RouteNames {
  RouteNames._();

  static const String home = '/';
  static const String invite = '/invite/:code';
  static const String paywall = '/paywall';
  static const String uploadLocal = '/upload-local';

  static String groupDetail(String groupId) => '/group/$groupId';

  /// [gallery]: pick photos from the gallery instead of opening the camera.
  static String scanReceipt(String groupId, {bool gallery = false}) =>
      '/group/$groupId/scan${gallery ? '?from=gallery' : ''}';
  static String assignItems(String groupId) => '/group/$groupId/assign-items';
  static String expenseDetail(String groupId, String expenseId) =>
      '/group/$groupId/expense/$expenseId';

  /// QR payment screen, starting with the debt of [fromMemberId].
  static String qrPayment(String groupId, {String? fromMemberId}) =>
      '/group/$groupId/qr'
      '${fromMemberId == null ? '' : '?from=$fromMemberId'}';
}
