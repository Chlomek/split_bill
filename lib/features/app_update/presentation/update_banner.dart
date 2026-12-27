import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/local_store.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../application/app_update.dart';

/// "Je dostupná nová verze": shown on the group list while a newer release
/// exists. "Později" hides that version until a newer one comes out.
class UpdateBanner extends ConsumerStatefulWidget {
  static const String dismissedKey = 'update_dismissed_version';

  const UpdateBanner({super.key});

  @override
  ConsumerState<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends ConsumerState<UpdateBanner> {
  bool _hidden = false;

  @override
  Widget build(BuildContext context) {
    final release = ref.watch(availableUpdateProvider).value;
    if (release == null || _hidden) return const SizedBox.shrink();
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getString(UpdateBanner.dismissedKey) == release.version) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: AmberNotice(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Je dostupná nová verze ${release.version}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (release.notes.isNotEmpty) Text(release.notes),
            Row(
              children: [
                TextButton(
                  onPressed: () => ref.read(openDownloadProvider)(release.url),
                  child: const Text('Stáhnout'),
                ),
                TextButton(
                  onPressed: () async {
                    setState(() => _hidden = true);
                    await prefs.setString(
                      UpdateBanner.dismissedKey,
                      release.version,
                    );
                  },
                  child: const Text('Později'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
