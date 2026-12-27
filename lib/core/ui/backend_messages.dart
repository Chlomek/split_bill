import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../backend/backend_api.dart';
import '../config/theme.dart';

const String offlineMessage =
    'Bez připojení k internetu. Zkus to znovu, až budeš online.';
const String conflictMessage = 'Někdo tenhle výdaj mezitím upravil';
const String rejectedMessage = 'Nepodařilo se uložit';
const String authFailedMessage = 'Přihlášení se nepovedlo. Zkus to znovu.';

/// What to tell the user when a server call fails.
String backendErrorMessage(Object error) => switch (error) {
  BackendOffline() => offlineMessage,
  BackendConflict() => conflictMessage,
  AuthWrongPassword() => 'Špatný e-mail nebo heslo.',
  AuthEmailTaken() => 'Tenhle e-mail už má jiný účet.',
  AuthIdentityTaken() => 'Tenhle Google účet už patří k jinému účtu.',
  AuthNoAccount() =>
    'Tenhle Google účet zatím nemá v Rozdělto žádné skupiny. Zkus jiný '
        'Google účet, nebo se přihlas e-mailem.',
  AuthWeakPassword() => 'Heslo je moc slabé. Zkus delší.',
  AuthInvalidEmail() => 'Tenhle e-mail nejde použít.',
  AuthRateLimited() => 'Moc pokusů. Zkus to za pár minut.',
  _ => rejectedMessage,
};

/// Runs an action that needs the server and shows a snackbar if it fails.
/// Returns whether it succeeded.
Future<bool> runOnline(
  BuildContext context,
  Future<void> Function() action,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await action();
    return true;
  } on Exception catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(backendErrorMessage(e))));
    return false;
  }
}

/// "Offline · aktualizováno 14:05": shown while the last refresh couldn't
/// reach the server, so people know the numbers may be behind.
String offlineNoteText(DateTime? lastSyncedAt) => lastSyncedAt == null
    ? 'Offline'
    : 'Offline · aktualizováno '
          '${DateFormat('HH:mm').format(lastSyncedAt.toLocal())}';

class OfflineNote extends StatelessWidget {
  final DateTime? lastSyncedAt;

  const OfflineNote({super.key, required this.lastSyncedAt});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
      child: Row(
        children: [
          const Icon(LucideIcons.cloudOff, size: 14, color: AppColors.muted),
          const SizedBox(width: 6),
          Text(
            offlineNoteText(lastSyncedAt),
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
