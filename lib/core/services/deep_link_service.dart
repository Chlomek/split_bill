/// Service for constructing and parsing group invitation deep links.
class DeepLinkService {
  final String appDomain;
  final String customScheme;

  const DeepLinkService({
    this.appDomain = 'splitbill.app',
    this.customScheme = 'splitbill',
  });

  /// Constructs an HTTPS Universal Link or App Link.
  String buildInviteUniversalLink(String inviteCode) {
    return 'https://$appDomain/invite/$inviteCode';
  }

  /// Constructs a custom URL scheme link.
  String buildInviteCustomSchemeLink(String inviteCode) {
    return '$customScheme://invite/$inviteCode';
  }

  static final RegExp _codeShape = RegExp(r'^[A-Z0-9]{4}-?[A-Z0-9]{4}$');

  /// Where an incoming `splitbill://invite/CODE` link should go, or null for
  /// ordinary app routes. The router sees only the path of a custom-scheme
  /// link, so `invite` (the host) may be missing and the path is just
  /// `/CODE`; a single segment shaped like a code is taken as an invite.
  static String? inviteRedirect(Uri uri) {
    final segments = uri.pathSegments;
    if (uri.host == 'invite' && segments.isNotEmpty) {
      return '/invite/${segments.first}';
    }
    if (segments.length == 1 && _codeShape.hasMatch(segments.first)) {
      return '/invite/${segments.first}';
    }
    return null;
  }

  /// Extracts the invite code from an incoming deep link URI.
  static String? extractInviteCode(Uri uri) {
    if (uri.pathSegments.isNotEmpty && uri.pathSegments.first == 'invite') {
      if (uri.pathSegments.length > 1) {
        return uri.pathSegments[1];
      }
    }
    // Also check query parameter fallback ?invite=CODE
    return uri.queryParameters['invite'];
  }
}
