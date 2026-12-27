import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/config/theme.dart';
import '../../../core/routing/route_names.dart';
import '../../../core/ui/backend_messages.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../auth/presentation/onboarding_view.dart';
import '../application/group_providers.dart';
import '../data/invite_repository.dart';

const String invalidInviteMessage = 'Pozvánka neplatí. Zkontroluj kód.';

/// Opened from an invite link or a typed code: shows which group it is and
/// lets the person take over a member without the app ("Jsem Honza"), so
/// expenses already split to that name become theirs, or join as new.
class JoinGroupScreen extends ConsumerWidget {
  final String code;

  const JoinGroupScreen({super.key, required this.code});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Joining uses the person's name, so someone who opened the link on a
    // fresh install says who they are first.
    final profile = ref.watch(profileProvider);
    return profile.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => _JoinView(code: code),
      data: (user) =>
          user == null ? const OnboardingView() : _JoinView(code: code),
    );
  }
}

class _JoinView extends ConsumerStatefulWidget {
  final String code;

  const _JoinView({required this.code});

  @override
  ConsumerState<_JoinView> createState() => _JoinViewState();
}

class _JoinViewState extends ConsumerState<_JoinView> {
  late Future<InvitePreview> _preview;
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _preview = ref.read(inviteRepositoryProvider).preview(widget.code);
  }

  Future<void> _join(String? claimMemberId) async {
    if (_joining) return;
    setState(() => _joining = true);
    final router = GoRouter.of(context);
    String? groupId;
    final ok = await runOnline(context, () async {
      groupId = await ref
          .read(inviteRepositoryProvider)
          .join(widget.code, claimMemberId: claimMemberId);
    });
    if (!mounted) return;
    if (!ok) {
      setState(() => _joining = false);
      return;
    }
    ref.invalidate(groupListProvider);
    ref.invalidate(groupDetailProvider);
    router.go(RouteNames.groupDetail(groupId!));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 12, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Zpět na skupiny',
                    onPressed: () => context.go(RouteNames.home),
                    icon: const Icon(LucideIcons.chevronLeft, size: 24),
                  ),
                  const Text(
                    'Pozvánka do skupiny',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<InvitePreview>(
                future: _preview,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final error = snapshot.error;
                  if (error != null) return _error(error);
                  return _choices(snapshot.data!);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _error(Object error) {
    final invalid = error is BackendRejected && error.code == 'SB404';
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      children: [
        Text(
          invalid ? invalidInviteMessage : backendErrorMessage(error),
          style: const TextStyle(
            fontSize: 16,
            height: 1.5,
            color: AppColors.body,
          ),
        ),
        const SizedBox(height: 18),
        if (!invalid) ...[
          AppButton(label: 'Zkusit znovu', onPressed: () => setState(_load)),
          const SizedBox(height: 10),
        ],
        AppButton(
          label: 'Zpět na skupiny',
          kind: AppButtonKind.ghost,
          onPressed: () => context.go(RouteNames.home),
        ),
      ],
    );
  }

  Widget _choices(InvitePreview preview) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      children: [
        Text(
          preview.groupName,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          preview.placeholders.isEmpty
              ? 'Připoj se a uvidíš výdaje i dluhy skupiny.'
              : 'Jsi někdo z nich? Výdaje rozdělené na to jméno pak budou '
                    'tvoje.',
          style: const TextStyle(
            fontSize: 15,
            height: 1.5,
            color: AppColors.body,
          ),
        ),
        const SizedBox(height: 20),
        for (final member in preview.placeholders) ...[
          AppButton(
            label: 'Jsem ${member.displayName}',
            kind: AppButtonKind.outline,
            onPressed: _joining ? null : () => _join(member.id),
          ),
          const SizedBox(height: 10),
        ],
        AppButton(
          label: 'Připojit se jako nový člen',
          onPressed: _joining ? null : () => _join(null),
        ),
      ],
    );
  }
}
