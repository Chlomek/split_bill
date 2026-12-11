import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/backend/backend_api.dart';
import '../../../core/utils/app_version.dart';

/// The newest published version, as set in the `app_release` table.
class AppRelease {
  final String version;
  final String url;
  final String notes;

  const AppRelease({
    required this.version,
    required this.url,
    required this.notes,
  });

  /// Null for anything that isn't a complete release.
  static AppRelease? fromJson(Object? json) {
    if (json is! Map) return null;
    final version = json['version'];
    final url = json['url'];
    if (version is! String || url is! String || version.isEmpty) return null;
    final notes = json['notes'];
    return AppRelease(
      version: version,
      url: url,
      notes: notes is String ? notes : '',
    );
  }
}

/// The version installed on this phone, e.g. name `0.1.3`, build `4`.
/// (With per-ABI builds Android's build number carries an ABI offset, so
/// updates are compared by [name].)
final installedVersionProvider = FutureProvider<({String name, String build})>((
  ref,
) async {
  final info = await PackageInfo.fromPlatform();
  return (name: info.version, build: info.buildNumber);
});

/// A newer release than the installed one, or null (also when the check
/// fails: not knowing is never an error to show).
///
/// Updates arrive as an APK for now. When the app is on Google Play this is
/// the one place to swap for Play's own update prompt.
final availableUpdateProvider = FutureProvider<AppRelease?>((ref) async {
  try {
    final installed = await ref.watch(installedVersionProvider.future);
    final json = await ref
        .read(backendApiProvider)
        .rpc('latest_app_release', const {});
    final release = AppRelease.fromJson(json);
    if (release == null) return null;
    return isNewerVersion(release.version, installed.name) ? release : null;
  } on Object {
    return null;
  }
});

/// Opens the download page in the browser. Replaceable in tests.
final openDownloadProvider = Provider<Future<void> Function(String url)>(
  (ref) =>
      (url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
);
