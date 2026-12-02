import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/core/services/deep_link_service.dart';

void main() {
  group('inviteRedirect', () {
    test('custom scheme link opens the join screen', () {
      expect(
        DeepLinkService.inviteRedirect(
          Uri.parse('splitbill://invite/ABCDEFGH'),
        ),
        '/invite/ABCDEFGH',
      );
    });

    test('custom scheme link with the host dropped (path only)', () {
      expect(
        DeepLinkService.inviteRedirect(Uri.parse('/ABCD-EFGH')),
        '/invite/ABCD-EFGH',
      );
    });

    test('app routes are left alone', () {
      expect(DeepLinkService.inviteRedirect(Uri.parse('/')), isNull);
      expect(DeepLinkService.inviteRedirect(Uri.parse('/group/abc')), isNull);
      expect(
        DeepLinkService.inviteRedirect(Uri.parse('/invite/ABCDEFGH')),
        isNull,
      );
      expect(DeepLinkService.inviteRedirect(Uri.parse('/paywall')), isNull);
    });
  });
}
