import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/config/theme.dart';
import '../../../core/routing/route_names.dart';
import '../../../core/sync/migration_service.dart';
import '../../../core/ui/backend_messages.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../groups/application/group_providers.dart';

/// Shown once after the update to shared groups, when the phone has groups
/// from before: upload them so friends can join, or start over.
class UploadLocalScreen extends ConsumerStatefulWidget {
  const UploadLocalScreen({super.key});

  @override
  ConsumerState<UploadLocalScreen> createState() => _UploadLocalScreenState();
}

class _UploadLocalScreenState extends ConsumerState<UploadLocalScreen> {
  bool _working = false;
  String? _error;

  Future<void> _run(Future<void> Function(MigrationService) action) async {
    setState(() {
      _working = true;
      _error = null;
    });
    final router = GoRouter.of(context);
    try {
      await action(ref.read(migrationServiceProvider));
    } on Exception catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = backendErrorMessage(e);
        });
      }
      return;
    }
    ref.invalidate(profileProvider);
    ref.invalidate(groupListProvider);
    ref.invalidate(groupDetailProvider);
    router.go(RouteNames.home);
  }

  Future<void> _askDiscard() async {
    final confirmed = await showPaperSheet<bool>(
      context,
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(title: 'Zahodit skupiny?'),
          const SizedBox(height: 8),
          const Text(
            'Skupiny, výdaje a vyrovnání z tohoto telefonu se smažou a '
            'začneš s prázdným seznamem. Tuto akci nelze vrátit.',
            style: TextStyle(fontSize: 15, height: 1.5, color: AppColors.body),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Zrušit',
                  kind: AppButtonKind.ghost,
                  onPressed: () => Navigator.of(context).pop(false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppButton(
                  label: 'Zahodit',
                  kind: AppButtonKind.danger,
                  onPressed: () => Navigator.of(context).pop(true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (confirmed == true) await _run((m) => m.discard());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            const Text(
              'Nahrát skupiny z tohoto telefonu?',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Skupiny jsou teď sdílené: přátelé se připojí kódem a každý '
              'vidí stejné výdaje a dluhy. Tvoje dosavadní skupiny jsou '
              'zatím jen v tomto telefonu. Nahraj je, ať o ně nepřijdeš.',
              style: TextStyle(
                fontSize: 15,
                height: 1.5,
                color: AppColors.body,
              ),
            ),
            const SizedBox(height: 24),
            if (_working)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Text('Chvilku…', style: TextStyle(fontSize: 15)),
                  ],
                ),
              )
            else ...[
              if (_error != null) ...[
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.red,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              AppButton(
                label: 'Nahrát',
                onPressed: () => _run((m) => m.upload()),
              ),
              const SizedBox(height: 10),
              AppButton(
                label: 'Zahodit a začít znovu',
                kind: AppButtonKind.ghost,
                onPressed: _askDiscard,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
