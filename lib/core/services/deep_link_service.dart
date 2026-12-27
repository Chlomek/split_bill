/// Service for constructing and parsing group invitation deep links.
class DeepLinkService {
  final String appDomain;

  const DeepLinkService({required this.appDomain});

  /// Constructs an HTTPS Universal Link or App Link.
  String buildInviteUniversalLink(String inviteCode) {
    return 'https://$appDomain/invite/$inviteCode';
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
}
