import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/config/theme.dart';
import '../../../core/routing/route_names.dart';
import '../../../core/services/export_service.dart';
import '../../../core/ui/backend_messages.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/text_formatter.dart';
import '../../expenses/domain/expense.dart';
import '../../expenses/presentation/add_expense_sheet.dart';
import '../../receipt_scan/presentation/assign_items_screen.dart';
import '../../settlements/domain/settlement.dart';
import '../../settlements/domain/settlement_debt.dart';
import '../application/group_providers.dart';
import '../data/invite_repository.dart';
import '../domain/group_event.dart';
import '../domain/group_member.dart';
import 'create_group_sheet.dart';
import 'group_visuals.dart';

enum _GroupMenuAction { rename, delete }

/// The hub of one group: who should pay whom (the person being paid shows a
/// QR and confirms the money arrived), member balances, and the history.
class GroupDetailScreen extends ConsumerWidget {
  final String groupId;

  const GroupDetailScreen({super.key, required this.groupId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(groupDetailProvider(groupId));

    return detailAsync.when(
      // Keep showing the data while it reloads (after every save).
      skipLoadingOnReload: true,
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Nepodařilo se načíst skupinu: $error')),
      ),
      data: (detail) {
        if (detail == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Tato skupina už neexistuje.')),
          );
        }
        return _GroupDetailView(detail: detail);
      },
    );
  }
}

class _GroupDetailView extends ConsumerStatefulWidget {
  final GroupDetail detail;

  const _GroupDetailView({required this.detail});

  @override
  ConsumerState<_GroupDetailView> createState() => _GroupDetailViewState();
}

class _GroupDetailViewState extends ConsumerState<_GroupDetailView> {
  bool _showAllHistory = false;

  GroupDetail get d => widget.detail;
  String get _groupId => d.group.id;

  @override
  void initState() {
    super.initState();
    // Opening a group fetches what the others added since.
    Future.microtask(() => ref.read(groupActionsProvider).refresh());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(context),
            if (d.offline) OfflineNote(lastSyncedAt: d.lastSyncedAt),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.emerald,
                onRefresh: () => ref.read(groupActionsProvider).refresh(),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                  children: [
                    if (d.unsplitExpenses.isNotEmpty) ...[
                      _unsplitBanner(context),
                      const SizedBox(height: 16),
                    ],
                    _settlementSlip(context),
                    const SizedBox(height: 24),
                    _members(context),
                    const SizedBox(height: 24),
                    _history(context),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _bottomBar(context),
    );
  }

  // ---------------------------------------------------------------------
  // Receipts waiting to be split
  // ---------------------------------------------------------------------

  /// One banner for all receipts with items nobody has claimed yet, so the
  /// others know to open them and take theirs.
  Widget _unsplitBanner(BuildContext context) {
    final waiting = d.unsplitExpenses;
    final n = waiting.length;
    final amount = CurrencyFormatter.compact(
      waiting.fold<double>(0, (s, e) => s + d.unsplitOf(e.id)),
    );
    final title = n == 1
        ? 'Účtenka čeká na rozdělení · $amount'
        : n < 5
        ? '$n účtenky čekají na rozdělení · $amount'
        : '$n účtenek čeká na rozdělení · $amount';

    return Semantics(
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openUnsplit(context, waiting),
          child: AmberNotice(
            child: Row(
              children: [
                const Icon(
                  LucideIcons.receipt,
                  size: 18,
                  color: AppColors.amberText,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        n == 1
                            ? '${waiting.single.title} · vezmi si své položky'
                            : 'Vezmi si své položky',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: AppColors.amberText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openUnsplit(BuildContext context, List<Expense> waiting) async {
    final router = GoRouter.of(context);
    var id = waiting.length == 1 ? waiting.single.id : null;
    id ??= await showPaperSheet<String>(
      context,
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(title: 'Čekají na rozdělení'),
          const SizedBox(height: 8),
          PaperCard(
            child: Column(
              children: [
                for (final (i, e) in waiting.indexed)
                  InkWell(
                    onTap: () => Navigator.of(context).pop(e.id),
                    child: Container(
                      height: 56,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        border: i == 0
                            ? null
                            : const Border(
                                top: BorderSide(color: AppColors.hairline),
                              ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            'zbývá ${CurrencyFormatter.compact(d.unsplitOf(e.id))}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.amberText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (id == null) return;
    router.push(
      RouteNames.assignItems(_groupId),
      extra: AssignItemsArgs(expenseId: id),
    );
  }

  // ---------------------------------------------------------------------
  // Header
  // ---------------------------------------------------------------------

  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Zpět na skupiny',
            onPressed: () => context.pop(),
            icon: const Icon(LucideIcons.chevronLeft, size: 24),
          ),
          Expanded(
            child: Text(
              d.group.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          // Icon only, so the group's name has the room.
          IconButton(
            tooltip: 'Pozvat do skupiny',
            onPressed: () => shareInvite(d.group),
            icon: const Icon(LucideIcons.userPlus, size: 20),
          ),
          PopupMenuButton<_GroupMenuAction>(
            tooltip: 'Další možnosti',
            icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
            color: AppColors.slip,
            onSelected: (action) => _onMenu(context, action),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _GroupMenuAction.rename,
                child: Text('Přejmenovat skupinu'),
              ),
              PopupMenuItem(
                value: _GroupMenuAction.delete,
                child: Text('Smazat skupinu'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Vyrovnání
  // ---------------------------------------------------------------------

  Widget _settlementSlip(BuildContext context) {
    final meId = d.me?.id;
    final paidToMe =
        meId != null &&
        d.owedToMe.isEmpty &&
        d.settlements.any((s) => s.toMemberId == meId);

    return Slip(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const Expanded(
                child: Text(
                  'Vyrovnání',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              if (d.debts.isNotEmpty)
                Text(
                  TextFormatter.plural(
                    d.debts.length,
                    'platba',
                    'platby',
                    'plateb',
                  ),
                  style: const TextStyle(fontSize: 12, color: AppColors.muted),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (d.debts.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Vše je vyrovnáno, nikdo nikomu nic nedluží.',
                style: TextStyle(fontSize: 14, color: AppColors.muted),
              ),
            ),
          for (var i = 0; i < d.debts.length; i++)
            _debtRow(context, d.debts[i], first: i == 0),
          if (paidToMe) ...[
            const SizedBox(height: 8),
            const DashedRule(),
            const SizedBox(height: 10),
            const Row(
              children: [
                Icon(LucideIcons.check, size: 18, color: AppColors.emeraldDark),
                SizedBox(width: 8),
                Text(
                  'Tobě už všichni zaplatili',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.emeraldDark,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _debtRow(
    BuildContext context,
    SettlementDebt debt, {
    required bool first,
  }) {
    final meId = d.me?.id;
    final incoming = debt.toMemberId == meId;
    final outgoing = debt.fromMemberId == meId;
    final from = d.memberName(debt.fromMemberId);
    final to = d.memberName(debt.toMemberId);

    final label = incoming
        ? TextSpan(
            children: [
              TextSpan(
                text: from,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const TextSpan(
                text: ' ti dluží',
                style: TextStyle(color: AppColors.muted),
              ),
            ],
          )
        : outgoing
        ? TextSpan(
            children: [
              const TextSpan(
                text: 'Dlužíš ',
                style: TextStyle(color: AppColors.muted),
              ),
              TextSpan(
                text: to,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          )
        : TextSpan(
            children: [
              TextSpan(
                text: from,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const TextSpan(
                text: ' → ',
                style: TextStyle(color: AppColors.muted),
              ),
              TextSpan(
                text: to,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          );

    // Money coming to you is "+" and green, money you owe "−" and red,
    // money between two others plain ink: the same rule as on the home
    // screen.
    final signed = incoming ? debt.amount : (outgoing ? -debt.amount : null);

    final row = LeaderRow(
      label: Text.rich(
        label,
        style: const TextStyle(fontSize: 15),
        overflow: TextOverflow.ellipsis,
      ),
      amount: signed == null
          ? CurrencyFormatter.compact(debt.amount)
          : CurrencyFormatter.compact(signed, signed: true),
      amountStyle: AppFonts.money(
        color: signed == null ? AppColors.ink : AppTheme.balanceColor(signed),
      ),
    );

    final border = BoxDecoration(
      border: first
          ? null
          : const Border(top: BorderSide(color: AppColors.hairline)),
    );

    // A debt owed to you is one row that opens the QR screen, where
    // "Přišly peníze?" is too; the others are only information.
    if (!incoming) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: border,
        child: row,
      );
    }
    return Container(
      decoration: border,
      child: Semantics(
        button: true,
        label:
            '$from ti dluží ${CurrencyFormatter.compact(debt.amount)}, '
            'ukázat QR platbu',
        excludeSemantics: true,
        child: InkWell(
          onTap: () => _openQr(context, debt),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Expanded(child: row),
                  const SizedBox(width: 6),
                  const Icon(
                    LucideIcons.qrCode,
                    size: 18,
                    color: AppColors.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openQr(BuildContext context, SettlementDebt debt) {
    // The QR screen asks for the account itself when there is none, and its
    // "Přišly peníze?" works without one, for cash.
    context.push(
      RouteNames.qrPayment(_groupId, fromMemberId: debt.fromMemberId),
    );
  }

  // ---------------------------------------------------------------------
  // Členové
  // ---------------------------------------------------------------------

  Widget _members(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          'Členové',
          trailing: Text(
            'celkem ${CurrencyFormatter.compact(d.totalSpent)}',
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ),
        PaperCard(
          child: Column(
            children: [
              for (var i = 0; i < d.members.length; i++)
                _memberRow(context, d.members[i], first: i == 0),
              InkWell(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(16),
                ),
                onTap: () => _addMember(context),
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppColors.hairline)),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        LucideIcons.plus,
                        size: 18,
                        color: AppColors.emerald,
                      ),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Přidat člena bez aplikace',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.emerald,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _memberRow(
    BuildContext context,
    GroupMember member, {
    required bool first,
  }) {
    final isMe = member.id == d.me?.id;
    final balance = d.balances[member.id] ?? 0;
    final String status;
    if (isMe) {
      status = balance > 0.005
          ? 'Dostaneš celkem'
          : (balance < -0.005 ? 'Dlužíš celkem' : 'Vyrovnáno');
    } else {
      status = balance > 0.005
          ? 'dostane'
          : (balance < -0.005 ? 'dluží' : 'vyrovnáno');
    }

    final canUnlink = _canUnlink(member);
    // When any row has a menu, every row keeps its place, so the amounts
    // stay in one column.
    final menuSlot = d.members.any(_canUnlink);

    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        border: first
            ? null
            : const Border(top: BorderSide(color: AppColors.hairline)),
      ),
      child: Row(
        children: [
          InitialsAvatar(
            name: isMe ? 'Ty' : member.displayName,
            tint: memberTint(d, member.id),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isMe ? 'Ty' : member.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Row(
                  children: [
                    // "bez aplikace" is itself the link that sends them an
                    // invite, so there is no separate "pozvat".
                    if (member.isVirtual)
                      Semantics(
                        button: true,
                        label:
                            'Bez aplikace, poslat pozvánku: '
                            '${member.displayName}',
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: () => shareInvite(d.group),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              'bez aplikace',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.emeraldDark,
                                decoration: TextDecoration.underline,
                                decorationColor: AppColors.emeraldDark,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Flexible(
                      child: Text(
                        member.isVirtual ? ' · $status' : status,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Text(
            isMe
                ? CurrencyFormatter.compact(balance, signed: true)
                : CurrencyFormatter.compact(balance.abs()),
            style: AppFonts.money(
              size: 14,
              color: isMe ? AppTheme.balanceColor(balance) : AppColors.ink,
            ),
          ),
          if (canUnlink)
            PopupMenuButton<String>(
              tooltip: 'Možnosti člena',
              icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
              color: AppColors.slip,
              onSelected: (_) => _unlink(context, member),
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'unlink',
                  child: Text('Odpojit od telefonu'),
                ),
              ],
            ),
          if (!canUnlink && menuSlot) const SizedBox(width: 48),
        ],
      ),
    );
  }

  /// Only the creator may unlink, never themselves: anyone with the invite
  /// code could take over an unlinked place.
  bool _canUnlink(GroupMember member) =>
      member.id != d.me?.id &&
      member.userId != null &&
      d.me?.id == d.group.createdByMemberId &&
      member.id != d.group.createdByMemberId;

  /// For a friend with a new or reset phone: the member becomes one without
  /// the app again, so they can take it over with the invite code.
  Future<void> _unlink(BuildContext context, GroupMember member) async {
    final confirmed = await _confirm(
      context,
      title: 'Odpojit od telefonu?',
      message:
          '${member.displayName} zůstane ve skupině i se svými výdaji. '
          'Na novém telefonu se připojí kódem pozvánky a vybere „Jsem '
          '${member.displayName}“.',
      confirmLabel: 'Odpojit',
    );
    if (!confirmed || !context.mounted) return;
    final ok = await runOnline(
      context,
      () => ref.read(inviteRepositoryProvider).unlink(member.id),
    );
    if (ok) {
      ref.invalidate(groupDetailProvider);
      ref.invalidate(groupListProvider);
    }
  }

  Future<void> _addMember(BuildContext context) async {
    final name = await _promptText(
      context,
      title: 'Přidat člena bez aplikace',
      hint: 'Jméno, třeba Honza',
      confirmLabel: 'Přidat',
    );
    if (name == null || !context.mounted) return;
    await runOnline(
      context,
      () => ref.read(groupActionsProvider).addVirtualMember(_groupId, name),
    );
  }

  // ---------------------------------------------------------------------
  // Historie
  // ---------------------------------------------------------------------

  Widget _history(BuildContext context) {
    final entries = <Object>[...d.expenses, ...d.settlements, ...d.events]
      ..sort((a, b) => _dateOf(b).compareTo(_dateOf(a)));
    final visible = _showAllHistory ? entries : entries.take(3).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          'Historie výdajů',
          trailing: entries.isEmpty
              ? null
              : TextButton.icon(
                  onPressed: _exportCsv,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.ink,
                    minimumSize: const Size(44, 44),
                  ),
                  icon: const Icon(LucideIcons.download, size: 16),
                  label: const Text(
                    'Export CSV',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
        ),
        if (entries.isEmpty)
          const PaperCard(
            radius: 14,
            padding: EdgeInsets.all(14),
            child: Text(
              'Zatím žádné výdaje. Vyfoť účtenku nebo zadej výdaj ručně.',
              style: TextStyle(fontSize: 14, color: AppColors.muted),
            ),
          ),
        for (final entry in visible) ...[
          switch (entry) {
            Expense e => _expenseRow(context, e),
            Settlement s => _settlementRow(context, s),
            _ => _eventRow(entry as GroupEvent),
          },
          const SizedBox(height: 8),
        ],
        if (!_showAllHistory && entries.length > 3)
          TextButton(
            onPressed: () => setState(() => _showAllHistory = true),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.emeraldDark,
              minimumSize: const Size.fromHeight(44),
            ),
            child: Text(
              'Zobrazit všech ${entries.length}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }

  Widget _historyTile({
    required String title,
    required String meta,
    required String amount,
    required VoidCallback onTap,
    required String id,
    bool muted = false,
  }) {
    final pending = d.pendingIds.contains(id);
    final failed = d.failedIds[id];
    return Material(
      color: muted ? AppColors.doneFill : AppColors.slip,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.muted,
                      ),
                    ),
                    if (pending)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.clock,
                              size: 12,
                              color: AppColors.amber,
                            ),
                            SizedBox(width: 4),
                            Text(
                              'Čeká na uložení',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.amber,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (failed != null) _failedActions(id, failed),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(amount, style: AppFonts.money(size: 14)),
              const SizedBox(width: 4),
              const Icon(
                LucideIcons.chevronRight,
                size: 16,
                color: AppColors.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A save the server refused: say so, and let the user send it again or
  /// drop it. Nothing is dropped without asking.
  Widget _failedActions(String id, String message) {
    final actions = ref.read(groupActionsProvider);
    const buttonStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(
            message,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.red,
            ),
          ),
          TextButton(
            onPressed: () => actions.retryUnsaved(id),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.emeraldDark,
              minimumSize: const Size(44, 36),
            ),
            child: const Text('Zkusit znovu', style: buttonStyle),
          ),
          TextButton(
            onPressed: () => actions.discardUnsaved(id),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.red,
              minimumSize: const Size(44, 36),
            ),
            child: const Text('Zahodit', style: buttonStyle),
          ),
        ],
      ),
    );
  }

  Widget _expenseRow(BuildContext context, Expense expense) {
    final payer = expense.paidByMemberId == d.me?.id
        ? 'ty'
        : d.memberName(expense.paidByMemberId);
    return _historyTile(
      id: expense.id,
      title: expense.title,
      meta: 'Platil(a): $payer · ${TextFormatter.dateTime(expense.createdAt)}',
      amount: CurrencyFormatter.compact(expense.totalAmount),
      onTap: () => context.push(RouteNames.expenseDetail(_groupId, expense.id)),
    );
  }

  Widget _settlementRow(BuildContext context, Settlement settlement) {
    return _historyTile(
      id: settlement.id,
      title:
          '${displayName(d, settlement.fromMemberId)} → '
          '${displayName(d, settlement.toMemberId)}',
      meta: 'Vyrovnání · ${TextFormatter.dateTime(settlement.createdAt)}',
      amount: CurrencyFormatter.compact(settlement.amount),
      muted: true,
      onTap: () => _confirmDeleteSettlement(context, settlement),
    );
  }

  /// A note everyone in the group sees, so unlinking someone is never
  /// done quietly. Nothing to open, so not tappable.
  Widget _eventRow(GroupEvent event) {
    final actor = event.actorMemberId == d.me?.id
        ? 'ty'
        : d.memberName(event.actorMemberId);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.doneFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          const Icon(LucideIcons.unlink, size: 16, color: AppColors.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${d.memberName(event.targetMemberId)} · '
                  'odpojen(a) od telefonu',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Odpojil(a): $actor · '
                  '${TextFormatter.dateTime(event.createdAt)}',
                  style: const TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static DateTime _dateOf(Object entry) => switch (entry) {
    Expense e => e.createdAt,
    Settlement s => s.createdAt,
    _ => (entry as GroupEvent).createdAt,
  };

  Future<void> _confirmDeleteSettlement(
    BuildContext context,
    Settlement settlement,
  ) async {
    final confirmed = await _confirm(
      context,
      title: 'Smazat vyrovnání?',
      message:
          'Platba ${CurrencyFormatter.compact(settlement.amount)} se '
          'odebere a dluh se vrátí do přehledu.',
      confirmLabel: 'Smazat',
    );
    if (confirmed && context.mounted) {
      await runOnline(
        context,
        () => ref.read(groupActionsProvider).deleteSettlement(settlement.id),
      );
    }
  }

  Future<void> _exportCsv() async {
    final dateFormat = DateFormat('yyyy-MM-dd HH:mm');
    final rows = <List<dynamic>>[
      ['Datum', 'Typ', 'Název', 'Platil', 'Komu / za koho', 'Částka', 'Měna'],
    ];
    for (final expense in d.expenses) {
      for (final split in d.splitsOf(expense.id)) {
        rows.add([
          dateFormat.format(expense.createdAt),
          'Výdaj',
          expense.title,
          d.memberName(expense.paidByMemberId),
          d.memberName(split.memberId),
          split.amountOwed.toStringAsFixed(2),
          'CZK',
        ]);
      }
    }
    for (final s in d.settlements) {
      rows.add([
        dateFormat.format(s.createdAt),
        'Vyrovnání',
        '',
        d.memberName(s.fromMemberId),
        d.memberName(s.toMemberId),
        s.amount.toStringAsFixed(2),
        'CZK',
      ]);
    }
    await ExportService.exportAndShareExpensesCsv(
      groupName: d.group.name,
      rows: rows,
    );
  }

  // ---------------------------------------------------------------------
  // Bottom bar and menu
  // ---------------------------------------------------------------------

  Widget _bottomBar(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.paper,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: AppButton(
                  label: 'Vyfotit účtenku',
                  icon: LucideIcons.camera,
                  fontSize: 15,
                  horizontalPadding: 10,
                  onPressed: () =>
                      context.push(RouteNames.scanReceipt(_groupId)),
                ),
              ),
              const SizedBox(width: 8),
              // Photos taken earlier (a long receipt can be several photos).
              // Some phones' scanners have no gallery shortcut of their own.
              Expanded(
                child: _TileButton(
                  label: 'Galerie',
                  semanticLabel: 'Vybrat fotky z galerie',
                  icon: LucideIcons.image,
                  onPressed: () => context.push(
                    RouteNames.scanReceipt(_groupId, gallery: true),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TileButton(
                  label: 'Ručně',
                  semanticLabel: 'Zadat výdaj ručně',
                  icon: LucideIcons.pencil,
                  onPressed: () => showAddExpenseSheet(context, _groupId),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onMenu(BuildContext context, _GroupMenuAction action) async {
    switch (action) {
      case _GroupMenuAction.rename:
        final name = await _promptText(
          context,
          title: 'Přejmenovat skupinu',
          hint: 'Název skupiny',
          initialValue: d.group.name,
          confirmLabel: 'Uložit',
        );
        if (name != null && context.mounted) {
          await runOnline(
            context,
            () => ref.read(groupActionsProvider).renameGroup(_groupId, name),
          );
        }
      case _GroupMenuAction.delete:
        final confirmed = await _confirm(
          context,
          title: 'Smazat skupinu?',
          message:
              'Skupina „${d.group.name}“ se smaže včetně všech výdajů a '
              'vyrovnání. Tuto akci nelze vrátit.',
          confirmLabel: 'Smazat',
        );
        if (!confirmed || !context.mounted) return;
        final ok = await runOnline(
          context,
          () => ref.read(groupActionsProvider).deleteGroup(_groupId),
        );
        if (ok && context.mounted) context.go(RouteNames.home);
    }
  }

  Future<String?> _promptText(
    BuildContext context, {
    required String title,
    required String hint,
    required String confirmLabel,
    String? initialValue,
  }) {
    final controller = TextEditingController(text: initialValue);
    return showPaperSheet<String>(
      context,
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(title: title),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (v) =>
                Navigator.of(context).pop(v.trim().isEmpty ? null : v.trim()),
            decoration: InputDecoration(hintText: hint),
          ),
          const SizedBox(height: 16),
          AppButton(
            label: confirmLabel,
            onPressed: () {
              final v = controller.text.trim();
              Navigator.of(context).pop(v.isEmpty ? null : v);
            },
          ),
        ],
      ),
    );
  }

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final result = await showPaperSheet<bool>(
      context,
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(title: title, showClose: false),
          const SizedBox(height: 8),
          Text(
            message,
            style: const TextStyle(
              fontSize: 15,
              height: 1.5,
              color: AppColors.body,
            ),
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
                  label: confirmLabel,
                  kind: AppButtonKind.danger,
                  onPressed: () => Navigator.of(context).pop(true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

/// A quarter-width outlined button: the icon above a short label.
class _TileButton extends StatelessWidget {
  final String label;
  final String semanticLabel;
  final IconData icon;
  final VoidCallback onPressed;

  const _TileButton({
    required this.label,
    required this.semanticLabel,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: SizedBox(
        height: 54,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            backgroundColor: AppColors.slip,
            foregroundColor: AppColors.ink,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: AppColors.outline),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.ui,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
