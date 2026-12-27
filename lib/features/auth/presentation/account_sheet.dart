import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/config/theme.dart';
import '../../../core/ui/backend_messages.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../../core/sync/outbox.dart';
import '../application/account_actions.dart';

/// "Zabezpečit účet": attach Google or an email and password to the
/// anonymous account, so the groups survive a lost or changed phone.
Future<void> showSecureAccountSheet(BuildContext context) =>
    showPaperSheet<void>(context, (_) => const _AccountSheet(signIn: false));

/// "Přihlásit se": get back into an account made on another phone.
Future<void> showSignInSheet(BuildContext context) =>
    showPaperSheet<void>(context, (_) => const _AccountSheet(signIn: true));

class _AccountSheet extends ConsumerStatefulWidget {
  final bool signIn;

  const _AccountSheet({required this.signIn});

  @override
  ConsumerState<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<_AccountSheet> {
  static const int minPassword = 8;

  final _email = TextEditingController();
  final _password = TextEditingController();
  late bool _signIn = widget.signIn;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  /// The email or Google account belongs to another account: offer to sign
  /// in to it instead.
  bool _taken = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _valid =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim()) &&
      _password.text.length >= (_signIn ? 1 : minPassword);

  /// Signing in leaves this phone's groups and unsent receipts behind:
  /// say so, and let the person back out.
  Future<bool> _confirmLeave() async {
    if (!_signIn) return true;
    final unsent = ref
        .read(outboxProvider)
        .entries
        .where((e) => e.state != OutboxState.sent)
        .length;
    if (!ref.read(accountActionsProvider).hasGroups && unsent == 0) {
      return true;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Opravdu se přihlásit?'),
        content: Text(
          'Skupiny na tomhle telefonu patří k nezabezpečenému účtu a po '
          'přihlášení je neuvidíš.'
          '${unsent > 0 ? ' Neodeslané účtenky ($unsent) se zahodí.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Zůstat'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Přihlásit a odejít'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _run(
    Future<void> Function(AccountActions a) action, {
    String? done,
  }) async {
    if (_busy) return;
    if (!await _confirmLeave() || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _taken = false;
    });
    final actions = ref.read(accountActionsProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await action(actions);
      TextInput.finishAutofillContext();
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            done ?? (_signIn ? 'Přihlášeno.' : 'Účet je zabezpečený.'),
          ),
        ),
      );
    } on AuthCancelled {
      if (mounted) setState(() => _busy = false);
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is BackendRejected
            ? authFailedMessage
            : backendErrorMessage(e);
        _taken = e is AuthEmailTaken || e is AuthIdentityTaken;
      });
    }
  }

  /// Signing out keeps the account on the server and wipes this phone's
  /// copy; say so, and what is lost (receipts not yet sent).
  Future<void> _signOut() async {
    final unsent = ref
        .read(outboxProvider)
        .entries
        .where((e) => e.state != OutboxState.sent)
        .length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Opravdu se odhlásit?'),
        content: Text(
          'Skupiny zůstanou v tvém účtu a po přihlášení se vrátí. Na tomhle '
          'telefonu zmizí.'
          '${unsent > 0 ? ' Neodeslané účtenky ($unsent) se zahodí.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Zůstat'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Odhlásit'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run((a) => a.signOut(), done: 'Odhlášeno.');
  }

  void _submit() {
    final email = _email.text.trim();
    final password = _password.text;
    _run(
      (a) => _signIn
          ? a.signInWithEmail(email, password)
          : a.secureWithEmail(email, password),
    );
  }

  void _google() =>
      _run((a) => _signIn ? a.signInWithGoogle() : a.secureWithGoogle());

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider);
    if (!_signIn && !account.isAnonymous) return _secured(account);

    final hasGroups = ref.read(accountActionsProvider).hasGroups;

    return SingleChildScrollView(
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(title: _signIn ? 'Přihlásit se' : 'Zabezpečit účet'),
            const SizedBox(height: 4),
            Text(
              _signIn
                  ? 'Máš účet z jiného telefonu? Přihlas se a skupiny se vrátí.'
                  : 'Ať o skupiny nepřijdeš, když ztratíš telefon nebo ho '
                        'vyměníš.',
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.mutedStrong,
              ),
            ),
            if (_signIn && hasGroups) ...[
              const SizedBox(height: 12),
              const AmberNotice(
                child: Text(
                  'Tenhle telefon má skupiny pod nezabezpečeným účtem. Po '
                  'přihlášení je neuvidíš.',
                ),
              ),
            ],
            const SizedBox(height: 16),
            AppButton(
              label: _signIn
                  ? 'Přihlásit přes Google'
                  : 'Pokračovat přes Google',
              kind: AppButtonKind.outline,
              onPressed: _busy ? null : _google,
            ),
            const SizedBox(height: 14),
            const Center(
              child: Text(
                'nebo',
                style: TextStyle(fontSize: 13, color: AppColors.muted),
              ),
            ),
            const SizedBox(height: 10),
            const FieldLabel('E-mail'),
            TextField(
              key: const Key('account_email'),
              controller: _email,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(hintText: 'jmeno@seznam.cz'),
            ),
            const SizedBox(height: 12),
            const FieldLabel('Heslo'),
            TextField(
              key: const Key('account_password'),
              controller: _password,
              autofillHints: [
                _signIn ? AutofillHints.password : AutofillHints.newPassword,
              ],
              textInputAction: TextInputAction.done,
              obscureText: !_showPassword,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _valid ? _submit() : null,
              decoration: InputDecoration(
                hintText: _signIn ? null : 'Aspoň $minPassword znaků',
                suffixIcon: IconButton(
                  tooltip: _showPassword ? 'Skrýt heslo' : 'Ukázat heslo',
                  icon: Icon(
                    _showPassword ? Icons.visibility_off : Icons.visibility,
                    size: 20,
                  ),
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                ),
              ),
            ),
            if (!_signIn) ...[
              const SizedBox(height: 6),
              const Text(
                'Heslo zatím nejde obnovit, tak si ho zapamatuj. Google tenhle '
                'problém nemá.',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(fontSize: 14, color: AppColors.red),
              ),
              if (_taken)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() {
                      _signIn = true;
                      _password.clear();
                      _error = null;
                      _taken = false;
                    }),
                    child: const Text('Přihlásit se do něj'),
                  ),
                ),
            ],
            const SizedBox(height: 16),
            AppButton(
              label: _signIn ? 'Přihlásit se' : 'Zabezpečit',
              onPressed: _valid && !_busy ? _submit : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _secured(AccountInfo account) {
    final how = account.provider == 'google'
        ? 'přes Google'
        : (account.email ?? 'e-mailem');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHeader(title: 'Zabezpečení účtu'),
        const SizedBox(height: 8),
        const Text(
          'Účet je zabezpečený',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text('Přihlášen: $how', style: const TextStyle(fontSize: 15)),
        const SizedBox(height: 8),
        const Text(
          'Na novém telefonu se přihlásíš tlačítkem „Přihlásit se“ na úvodní '
          'obrazovce.',
          style: TextStyle(fontSize: 14, color: AppColors.mutedStrong),
        ),
        const SizedBox(height: 16),
        AppButton(
          label: 'Hotovo',
          kind: AppButtonKind.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _busy ? null : _signOut,
          child: const Text(
            'Odhlásit se',
            style: TextStyle(color: AppColors.red),
          ),
        ),
      ],
    );
  }
}
