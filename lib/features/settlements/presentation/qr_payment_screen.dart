import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/config/theme.dart';
import '../../../core/ui/backend_messages.dart';
import '../../../core/services/qr_image_service.dart';
import '../../../core/services/qr_payment_service.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/iban_validator.dart';
import '../../auth/presentation/iban_setup_sheet.dart';
import '../../groups/application/group_actions.dart';
import '../../groups/application/group_detail.dart';
import '../../groups/application/group_providers.dart';
import '../domain/settlement.dart';
import '../domain/settlement_debt.dart';

enum _Step { idle, asking, done }

/// Full-screen QR payment shown by the person being paid. Walks through
/// everyone who owes them, one after another.
class QrPaymentScreen extends ConsumerStatefulWidget {
  final String groupId;
  final String? fromMemberId;

  const QrPaymentScreen({super.key, required this.groupId, this.fromMemberId});

  @override
  ConsumerState<QrPaymentScreen> createState() => _QrPaymentScreenState();
}

class _QrPaymentScreenState extends ConsumerState<QrPaymentScreen> {
  /// Debts owed to the user when the screen opened; settling one does not
  /// reshuffle the queue.
  List<SettlementDebt>? _queue;
  int _index = 0;
  _Step _step = _Step.idle;

  /// Payments recorded on this screen, by position in the queue, so paging
  /// back to a paid debt shows it as paid instead of offering it again.
  final Map<int, Settlement> _recorded = {};

  /// A payment is being saved; a second tap must not record it twice.
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Full brightness while the code is on screen, so the payer's bank app
    // reads it the first time. Only this app's brightness changes, and it
    // goes back when the screen closes.
    _setBrightness(
      () => ScreenBrightness.instance.setApplicationScreenBrightness(1),
    );
  }

  @override
  void dispose() {
    _setBrightness(ScreenBrightness.instance.resetApplicationScreenBrightness);
    super.dispose();
  }

  static Future<void> _setBrightness(Future<void> Function() change) async {
    try {
      await change();
    } catch (e) {
      // Not every device allows it (or tests have no plugin); the code
      // still works at the normal brightness.
      debugPrint('Screen brightness not changed: $e');
    }
  }

  void _show(int index) {
    if (_saving) return;
    setState(() {
      _index = index;
      _step = _recorded.containsKey(index) ? _Step.done : _Step.idle;
    });
  }

  /// The next debt not paid yet, going round to the start of the queue.
  int? _nextUnpaid(int length) {
    for (var i = 1; i < length; i++) {
      final index = (_index + i) % length;
      if (!_recorded.containsKey(index)) return index;
    }
    return null;
  }

  /// Moves to another person in the queue (arrows or a swipe).
  void _go(int delta, int length) {
    final next = _index + delta;
    if (next < 0 || next >= length) return;
    _show(next);
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(groupDetailProvider(widget.groupId)).valueOrNull;
    final iban = ref.watch(ibanProvider).valueOrNull;

    if (detail != null && _queue == null) {
      final queue = detail.owedToMe;
      final start = queue.indexWhere(
        (d) => d.fromMemberId == widget.fromMemberId,
      );
      _queue = queue;
      _index = start < 0 ? 0 : start;
    }
    final queue = _queue ?? const <SettlementDebt>[];
    final debt = _index < queue.length ? queue[_index] : null;

    return Theme(
      data: Theme.of(
        context,
      ).copyWith(scaffoldBackgroundColor: AppColors.night),
      child: Scaffold(
        body: SafeArea(
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: AppColors.nightText),
            child: Column(
              children: [
                _header(context, detail, queue),
                if (queue.length > 1 && debt != null) _pager(queue.length),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragEnd: (details) {
                      final v = details.primaryVelocity ?? 0;
                      if (v.abs() < 200) return;
                      _go(v < 0 ? 1 : -1, queue.length);
                    },
                    child: detail == null
                        ? const Center(child: CircularProgressIndicator())
                        : debt == null
                        ? _nothingOwed(context)
                        : iban == null || iban.isEmpty
                        ? _noIban(context, detail, debt)
                        : _body(detail, debt, iban),
                  ),
                ),
                // "Přišly peníze?" works without an account too, for cash.
                if (detail != null && debt != null)
                  _footer(
                    context,
                    detail,
                    debt,
                    queue,
                    iban == null || iban.isEmpty ? null : iban,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(
    BuildContext context,
    GroupDetail? detail,
    List<SettlementDebt> queue,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Zavřít',
            onPressed: () => context.pop(),
            icon: const Icon(LucideIcons.x, color: AppColors.nightText),
          ),
          Expanded(
            child: Text(
              detail?.group.name ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.nightMuted,
              ),
            ),
          ),
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  /// "‹ 1 z 3 ›": who else owes you, with arrows (swiping works too).
  Widget _pager(int length) {
    Widget arrow(IconData icon, String tooltip, int delta) {
      final enabled = (_index + delta) >= 0 && (_index + delta) < length;
      return IconButton(
        tooltip: tooltip,
        onPressed: enabled ? () => _go(delta, length) : null,
        color: AppColors.nightText,
        disabledColor: AppColors.nightOutline,
        icon: Icon(icon, size: 22),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          arrow(LucideIcons.chevronLeft, 'Předchozí', -1),
          SizedBox(
            width: 64,
            child: Text(
              '${_index + 1} z $length',
              textAlign: TextAlign.center,
              style: AppFonts.money(
                size: 14,
                weight: FontWeight.w500,
                color: AppColors.nightMuted,
              ),
            ),
          ),
          arrow(LucideIcons.chevronRight, 'Další', 1),
        ],
      ),
    );
  }

  Widget _nothingOwed(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'Nikdo ti teď nic nedluží.',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 18),
          AppButton(
            label: 'Zpět do skupiny',
            onDark: true,
            onPressed: () => context.pop(),
          ),
        ],
      ),
    );
  }

  Widget _noIban(
    BuildContext context,
    GroupDetail detail,
    SettlementDebt debt,
  ) {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Pro QR platbu potřebuješ zadat svůj účet.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 18),
          AppButton(
            label: 'Zadat účet',
            onDark: true,
            onPressed: () => showIbanSetupSheet(
              context,
              reason:
                  '${detail.memberName(debt.fromMemberId)} ti dluží '
                  '${CurrencyFormatter.compact(debt.amount)}.',
              saveLabel: 'Uložit a ukázat QR',
            ),
          ),
        ],
      ),
    );
  }

  /// Shares the payment details as text together with an image of the
  /// QR Platba code, so the payer can scan it from another screen or save it.
  Future<void> _share(
    GroupDetail detail,
    SettlementDebt debt,
    String iban,
  ) async {
    final account = IbanValidator.toCzechAccount(iban);
    final text = QrPaymentService.shareText(
      debtorName: detail.memberName(debt.fromMemberId),
      groupName: detail.group.name,
      amount: CurrencyFormatter.format(debt.amount),
      account: account,
      iban: IbanValidator.pretty(iban),
      message: _message(detail, debt),
    );

    final files = <XFile>[];
    try {
      final png = await QrImageService.paymentCardPng(
        payload: QrPaymentService.generateSpayd(
          iban: iban,
          amount: debt.amount,
          currency: debt.currency,
          message: _message(detail, debt),
        ),
        heading: 'Rozdělto · ${detail.group.name}',
        title:
            '${detail.memberName(debt.fromMemberId)} → '
            '${detail.me?.displayName ?? detail.memberName(debt.toMemberId)}',
        amount: CurrencyFormatter.compact(debt.amount),
        footer: 'QR Platba · ${debt.currency} · naskenuj v bance',
      );
      final file = await QrImageService.writeTemp(png);
      files.add(XFile(file.path, mimeType: 'image/png'));
    } catch (e, stackTrace) {
      // Without the image the text alone still lets them pay.
      debugPrint('QR image for sharing failed: $e\n$stackTrace');
    }

    await SharePlus.instance.share(
      ShareParams(text: text, files: files.isEmpty ? null : files),
    );
  }

  String _message(GroupDetail detail, SettlementDebt debt) =>
      '${detail.group.name} · ${detail.memberName(debt.fromMemberId)}';

  Widget _body(GroupDetail detail, SettlementDebt debt, String iban) {
    final who = detail.memberName(debt.fromMemberId);
    final payload = QrPaymentService.generateSpayd(
      iban: iban,
      amount: debt.amount,
      currency: debt.currency,
      message: _message(detail, debt),
    );
    final fields = <(String, String)>[
      if (IbanValidator.toCzechAccount(iban) != null)
        ('Účet', IbanValidator.toCzechAccount(iban)!),
      ('IBAN', IbanValidator.pretty(iban)),
      ('Částka', CurrencyFormatter.format(debt.amount)),
      ('Zpráva', _message(detail, debt)),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      children: [
        Slip(
          darkShadow: true,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 26),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: AppColors.ink),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        '$who ti dluží',
                        style: const TextStyle(fontSize: 15),
                      ),
                    ),
                    Text(
                      CurrencyFormatter.compact(debt.amount),
                      style: AppFonts.money(size: 26),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const DashedRule(),
                const SizedBox(height: 12),
                Semantics(
                  label:
                      'QR kód pro platbu '
                      '${CurrencyFormatter.compact(debt.amount)} od $who na '
                      'tvůj účet',
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(16),
                    child: QrImageView(
                      data: payload,
                      version: QrVersions.auto,
                      size: 230,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: AppColors.ink,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'QR Platba · ${debt.currency}',
                  style: AppFonts.money(
                    size: 12,
                    weight: FontWeight.w400,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Ukaž kód, ať ho $who naskenuje v bankovní aplikaci.',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 14,
            height: 1.5,
            color: AppColors.nightMuted,
          ),
        ),
        const SizedBox(height: 14),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.nightPanel,
              borderRadius: BorderRadius.circular(14),
            ),
            child: ExpansionTile(
              title: const Text(
                'Platba ručně, bez QR',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.nightText,
                ),
              ),
              iconColor: AppColors.nightText,
              collapsedIconColor: AppColors.nightText,
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              children: [
                for (final (label, value) in fields)
                  Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: Color(0xFF3A3934))),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 60,
                          child: Text(
                            label,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.nightMuted,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            value,
                            style: AppFonts.money(
                              size: 13,
                              weight: FontWeight.w400,
                              color: AppColors.nightText,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: value));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('$label zkopírováno.')),
                            );
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.nightText,
                            side: const BorderSide(
                              color: AppColors.nightOutline,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text(
                            'Kopírovat',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _footer(
    BuildContext context,
    GroupDetail detail,
    SettlementDebt debt,
    List<SettlementDebt> queue,
    String? iban,
  ) {
    final who = detail.memberName(debt.fromMemberId);
    final nextIndex = _nextUnpaid(queue.length);
    final next = nextIndex == null ? null : queue[nextIndex];

    Widget content;
    switch (_step) {
      case _Step.idle:
        content = Row(
          children: [
            Expanded(
              child: AppButton(
                label: 'Přišly peníze?',
                kind: AppButtonKind.ghost,
                onDark: true,
                onPressed: () => setState(() => _step = _Step.asking),
              ),
            ),
            if (iban != null) ...[
              const SizedBox(width: 8),
              AppButton(
                label: 'Sdílet',
                icon: LucideIcons.share2,
                kind: AppButtonKind.ghost,
                onDark: true,
                onPressed: () => _share(detail, debt, iban),
              ),
            ],
          ],
        );
      case _Step.asking:
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Zkontroluj v bance, že ti $who poslal(a) '
              '${CurrencyFormatter.compact(debt.amount)}.',
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Ano, přišly',
                    onDark: true,
                    onPressed: _saving ? null : () => _confirm(debt),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton(
                  label: 'Ještě ne',
                  kind: AppButtonKind.ghost,
                  onDark: true,
                  onPressed: _saving
                      ? null
                      : () => setState(() => _step = _Step.idle),
                ),
              ],
            ),
          ],
        );
      case _Step.done:
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  LucideIcons.check,
                  size: 18,
                  color: AppColors.mintBright,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$who: vyrovnáno.',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                TextButton(
                  onPressed: _undo,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.mintBright,
                  ),
                  child: const Text(
                    'Vrátit',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (next != null)
              AppButton(
                label: 'Další: ${detail.memberName(next.fromMemberId)}',
                onDark: true,
                trailing: Text(
                  CurrencyFormatter.compact(next.amount),
                  style: AppFonts.money(size: 15, color: AppColors.mintInk),
                ),
                onPressed: () => _show(nextIndex!),
              )
            else
              AppButton(
                label: 'Všichni ti zaplatili · Hotovo',
                onDark: true,
                onPressed: () => context.pop(),
              ),
          ],
        );
    }

    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.nightLine)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: content,
    );
  }

  Future<void> _confirm(SettlementDebt debt) async {
    // The button may be tapped again before it is redrawn.
    if (_saving || _recorded.containsKey(_index)) return;
    final index = _index;
    setState(() => _saving = true);
    try {
      final settlement = await ref
          .read(groupActionsProvider)
          .addSettlement(
            groupId: widget.groupId,
            fromMemberId: debt.fromMemberId,
            toMemberId: debt.toMemberId,
            amount: debt.amount,
          );
      _recorded[index] = settlement;
      _step = _Step.done;
    } finally {
      _saving = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _undo() async {
    final index = _index;
    final recorded = _recorded[index];
    if (recorded != null) {
      final ok = await runOnline(
        context,
        () => ref.read(groupActionsProvider).deleteSettlement(recorded.id),
      );
      if (!ok) return;
    }
    if (mounted) {
      setState(() {
        _recorded.remove(index);
        if (_index == index) _step = _Step.idle;
      });
    }
  }
}
