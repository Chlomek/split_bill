import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/config/theme.dart';
import '../../../core/routing/route_names.dart';
import '../../../core/ui/backend_messages.dart';
import '../../../core/ui/question_sheets.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../../core/utils/assignment_calculator.dart';
import '../../../core/utils/assignment_merge.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/split_calculator.dart';
import '../../expenses/domain/expense.dart';
import '../../expenses/domain/expense_item.dart';
import '../../groups/application/group_actions.dart';
import '../../groups/application/group_detail.dart';
import '../../groups/application/group_providers.dart';
import '../../groups/presentation/group_visuals.dart';
import '../domain/receipt_scan_result.dart';
import '../domain/scanned_receipt_item.dart';
import 'assign_line.dart';
import 'assign_line_row.dart';
import 'assign_panel_widgets.dart';
import 'assign_summary_sheet.dart';
import 'edit_line_sheet.dart';

/// What the assignment screen works on: a fresh scan, or an existing
/// expense whose split is being edited.
class AssignItemsArgs {
  final ReceiptScanResult? scan;
  final String? expenseId;

  const AssignItemsArgs({this.scan, this.expenseId});
}

/// Undo point: lines and their assignments.
class _Snapshot {
  final List<AssignLine> lines;
  final Map<String, LineAssignment> assign;

  _Snapshot(List<AssignLine> lines, Map<String, LineAssignment> assign)
    : lines = lines.map((l) => l.copy()).toList(),
      assign = Map.of(assign);
}

class _Notice {
  final String text;
  final _Snapshot? undo;

  const _Notice(this.text, [this.undo]);
}

const String _everyone = '__all';

/// Screen 3 of the design: pick a person in the bar at the bottom, then tap
/// the lines they had. One tap is one piece; single-piece lines are shared
/// evenly between everyone who tapped them.
class AssignItemsScreen extends ConsumerStatefulWidget {
  final String groupId;
  final AssignItemsArgs args;

  const AssignItemsScreen({
    super.key,
    required this.groupId,
    this.args = const AssignItemsArgs(),
  });

  @override
  ConsumerState<AssignItemsScreen> createState() => _AssignItemsScreenState();
}

class _AssignItemsScreenState extends ConsumerState<AssignItemsScreen> {
  final _uuid = const Uuid();

  bool _initialized = false;
  late List<AssignLine> _lines;
  Map<String, LineAssignment> _assign = {};
  double? _receiptTotal;
  String _title = 'Účtenka';
  String? _source;
  Expense? _editing;

  /// The lines and assignments as they were when an existing expense was
  /// opened, to tell what this person changed if someone else saves first.
  List<MergeLine>? _original;
  String? _originalPayer;
  String? _originalTitle;

  String _selected = '';
  String? _payer;
  _Notice? _notice;
  ({String lineId, String memberId})? _over;
  bool _leaving = false;
  bool _taught = false;
  bool _saving = false;

  void _init(GroupDetail detail) {
    if (_initialized) return;
    _initialized = true;
    final meId = detail.me?.id ?? detail.members.first.id;
    _selected = meId;
    _payer = meId;

    final expenseId = widget.args.expenseId;
    final scan = widget.args.scan;
    if (expenseId != null) {
      final expense = detail.expenses
          .where((e) => e.id == expenseId)
          .firstOrNull;
      _editing = expense;
      if (expense != null) {
        _title = expense.title;
        _payer = expense.paidByMemberId;
        _receiptTotal = expense.totalAmount;
        _source = expense.source;
      }
      final items = detail.itemsOf(expenseId);
      _lines = [for (final item in items) AssignLine.fromItem(item)];
      _assign = {for (final item in items) item.id: item.assignment};
      _original = _mergeView(_lines, _assign);
      _originalPayer = _payer;
      _originalTitle = _title;
    } else {
      final merchant = scan?.merchantName?.trim() ?? '';
      if (merchant.isNotEmpty) _title = merchant;
      _receiptTotal = scan?.totalAmount;
      _source = switch (scan?.scannerType) {
        ReceiptScannerType.aiVision => 'ai',
        ReceiptScannerType.mlKit => 'device',
        _ => null,
      };
      _lines = [
        for (final item in scan?.items ?? const <ScannedReceiptItem>[])
          AssignLine(
            id: item.id,
            name: item.name,
            quantity: item.quantity < 1 ? 1 : item.quantity,
            lineTotal: item.price * (item.quantity < 1 ? 1 : item.quantity),
            discount: item.discount,
          ),
      ];
    }
  }

  // ---------------------------------------------------------------------
  // Derived values
  // ---------------------------------------------------------------------

  List<String> _memberIds(GroupDetail d) {
    final ids = d.members.map((m) => m.id).toList();
    final me = d.me?.id;
    if (me != null && ids.remove(me)) ids.insert(0, me);
    return ids;
  }

  LineAssignment _a(String lineId) => _assign[lineId] ?? LineAssignment.none;

  bool get _hasWork => _assign.values.any((a) => !a.isEmpty);

  String _kc(double crowns) => CurrencyFormatter.compact(crowns);
  String _kcMinor(int minor) => _kc(SplitCalculator.fromMinor(minor));

  // ---------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------

  _Snapshot _snap() => _Snapshot(_lines, _assign);

  void _setLine(String lineId, LineAssignment next, [_Notice? notice]) {
    setState(() {
      _assign = {..._assign, lineId: next};
      _over = null;
      _leaving = false;
      _notice = notice;
    });
  }

  void _tap(GroupDetail d, AssignLine line) {
    final a = _a(line.id);
    final members = _memberIds(d);
    final undo = _snap();

    if (_selected == _everyone) {
      final next = !a.everyone;
      final takers = a.takers(members);
      _setLine(
        line.id,
        a.copyWith(everyone: next),
        _Notice(
          next
              ? '${line.name} teď platí všichni rovným dílem.'
              : '${line.name} už neplatí všichni.'
                    '${takers.isEmpty ? '' : ' Zpátky u: ${takers.map((m) => displayName(d, m)).join(', ')}.'}',
          undo,
        ),
      );
      return;
    }

    if (a.everyone) {
      // Everyone shares it: tapping a person leaves them out, so "everyone
      // except one" is two taps. Multi-piece lines are handed out by piece.
      final rest = AssignmentCalculator.leaveOut(
        line.receiptLine,
        members,
        _selected,
      );
      if (rest == null) {
        setState(() {
          _over = null;
          _notice = _Notice(
            '${line.name} platí všichni. Zrušíš to v režimu Všichni.',
          );
        });
        return;
      }
      _setLine(
        line.id,
        rest,
        _Notice(
          '${line.name}: ${displayName(d, _selected)} vynechán(a), ostatní po '
          '${_kc(line.lineTotal / rest.takers(members).length)}.',
          undo,
        ),
      );
      return;
    }

    final sel = _selected;
    if (line.quantity <= 1) {
      final on = a.piecesOf(sel) > 0;
      final others = a.takers(members).where((m) => m != sel).toList();
      final after = on ? others : [...others, sel];
      final notice = others.isEmpty
          ? null
          : _Notice(
              '${line.name}: ${after.map((m) => displayName(d, m).toLowerCase() == 'ty' ? 'ty' : displayName(d, m)).join(' a ')}'
              '${after.length > 1 ? ', po ${_kc(line.lineTotal / after.length)}' : ''}.',
              undo,
            );
      _setLine(
        line.id,
        AssignmentCalculator.normalizeEveryone(
          a.withPieces(sel, on ? 0 : 1),
          line.receiptLine,
          members,
        ),
        notice,
      );
      return;
    }

    if (a.taps < line.quantity) {
      final nextCount = a.piecesOf(sel) + 1;
      final teach = !_taught && nextCount == 1;
      if (teach) _taught = true;
      _setLine(
        line.id,
        a.withPieces(sel, nextCount),
        teach
            ? _Notice(
                '1 z ${line.quantity}\u00A0ks: ${displayName(d, sel)}. Klepni znovu za '
                'další kus, podržením řádku opravíš cenu.',
              )
            : null,
      );
      return;
    }

    setState(() {
      _over = (lineId: line.id, memberId: sel);
      _notice = null;
    });
  }

  void _confirmOver(GroupDetail d) {
    final over = _over;
    if (over == null) return;
    final line = _lines.firstWhere((l) => l.id == over.lineId);
    final a = _a(line.id);
    _setLine(
      line.id,
      a.withPieces(over.memberId, a.piecesOf(over.memberId) + 1),
      _Notice(
        '${line.name} se teď dělí poměrně podle ${a.taps + 1} klepnutí.',
        _snap(),
      ),
    );
  }

  void _minus(AssignLine line) {
    final a = _a(line.id);
    if (_selected == _everyone) {
      _setLine(
        line.id,
        a.copyWith(everyone: false),
        _Notice('${line.name} už neplatí všichni.', _snap()),
      );
      return;
    }
    _setLine(line.id, a.withPieces(_selected, a.piecesOf(_selected) - 1));
  }

  void _reset() {
    final undo = _snap();
    setState(() {
      _assign = {};
      _over = null;
      _notice = _Notice('Rozdělení vymazáno. Ceny a položky zůstaly.', undo);
    });
  }

  void _restToAll(AssignmentResult result) {
    final undo = _snap();
    setState(() {
      _assign = {
        ..._assign,
        for (final id in result.openLineIds)
          id: _a(id).copyWith(restToEveryone: true),
      };
      _over = null;
      _notice = _Notice(
        'Zbytek ${_kcMinor(result.openMinor)} teď platí všichni rovným dílem.',
        undo,
      );
    });
  }

  void _undo() {
    final snap = _notice?.undo;
    if (snap == null) return;
    setState(() {
      _lines = snap.lines;
      _assign = snap.assign;
      _notice = null;
      _over = null;
    });
  }

  void _addLine({String name = 'Nová položka', double total = 0}) {
    final line = AssignLine(
      id: _uuid.v4(),
      name: name,
      quantity: 1,
      lineTotal: total,
    );
    setState(() => _lines.add(line));
    _editLine(line);
  }

  Future<void> _editLine(AssignLine line) async {
    final undo = _snap();
    final deleted = await showPaperSheet<bool>(
      context,
      (_) => EditLineSheet(line: line, onChanged: () => setState(() {})),
    );
    if (deleted == true) {
      setState(() {
        _lines.removeWhere((l) => l.id == line.id);
        _assign = Map.of(_assign)..remove(line.id);
        _notice = _Notice('Smazáno: ${line.name}.', undo);
      });
    }
  }

  Future<void> _pickPayer(GroupDetail d) async {
    final picked = await showPaperSheet<String>(
      context,
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(title: 'Kdo zaplatil účet?', showClose: false),
          const SizedBox(height: 8),
          PaperCard(
            child: Column(
              children: [
                for (final (i, id) in _memberIds(d).indexed)
                  InkWell(
                    onTap: () => Navigator.of(context).pop(id),
                    child: Container(
                      height: 52,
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
                              displayName(d, id),
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: id == _payer
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.slip,
                              border: Border.all(
                                color: id == _payer
                                    ? AppColors.emerald
                                    : AppColors.outline,
                                width: id == _payer ? 7 : 2,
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
      ),
    );
    if (picked != null) setState(() => _payer = picked);
  }

  Future<void> _openSummary(GroupDetail d, AssignmentResult result) async {
    setState(() => _notice = null);
    final action = await showPaperSheet<SummaryAction>(
      context,
      (_) => AssignSummarySheet(
        result: result,
        members: _memberIds(d),
        payer: _payer!,
        meId: d.me?.id,
        nameOf: (id) => displayName(d, id),
      ),
    );
    if (!mounted) return;
    if (action == SummaryAction.save) {
      await _save(d, result);
    } else if (action == SummaryAction.addMissingLine) {
      _addLine(
        name: 'Chybějící položka',
        total: SplitCalculator.fromMinor(result.differenceMinor),
      );
    }
  }

  Future<void> _save(GroupDetail d, AssignmentResult result) async {
    if (_saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    var lines = _lines.map((l) => l.copy()).toList();
    var assign = Map.of(_assign);
    var merged = false;

    try {
      try {
        await _saveExpense(_sharesOf(result), lines, assign);
      } on BackendConflict {
        // Someone saved this receipt meanwhile, typically claiming their
        // own items. Put this person's changes on top of that copy and try
        // once more; if the lines themselves changed, give up as before.
        final retry = await _mergeLatest(lines, assign);
        if (retry == null) rethrow;
        (lines, assign, result) = retry;
        merged = true;
        await _saveExpense(_sharesOf(result), lines, assign);
      }
    } on Exception catch (e) {
      // Only an edit reaches the server here; a new expense waits in the
      // outbox and never fails this way.
      messenger.showSnackBar(SnackBar(content: Text(backendErrorMessage(e))));
      if (e is BackendConflict) {
        // This copy is out of date; the group now shows the latest one.
        router.go(RouteNames.groupDetail(widget.groupId));
      } else if (mounted) {
        setState(() => _saving = false);
      }
      return;
    }

    final shares = _sharesOf(result);
    final meId = d.me?.id;
    final othersOwe = shares.entries
        .where((e) => e.key != _payer)
        .fold<double>(0, (s, e) => s + e.value);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          merged
              ? 'Mezitím si někdo vzal položky, spojili jsme to.'
              : result.openMinor > 0
              ? 'Uloženo. Zbývá rozdělit ${_kcMinor(result.openMinor)}, '
                    'ostatní si položky doplní.'
              : _payer == meId && othersOwe > 0
              ? 'Uloženo. Ostatní ti pošlou ${_kc(othersOwe)}.'
              : 'Výdaj uložen a dluhy přepočítány.',
        ),
      ),
    );
    router.go(RouteNames.groupDetail(widget.groupId));
  }

  /// What is stored per member. Whatever nobody has claimed yet goes into
  /// the payer's share, so the shares always add up to the receipt total
  /// and every app version computes the same balances. The items keep who
  /// took what, so the open amount is worked out again from them.
  Map<String, double> _sharesOf(AssignmentResult result) {
    final minor = Map<String, int>.of(result.shares);
    if (result.openMinor > 0) {
      final payer = _payer!;
      minor[payer] = (minor[payer] ?? 0) + result.openMinor;
    }
    return {
      for (final e in minor.entries) e.key: SplitCalculator.fromMinor(e.value),
    };
  }

  Future<void> _saveExpense(
    Map<String, double> shares,
    List<AssignLine> lines,
    Map<String, LineAssignment> assign,
  ) async {
    await ref
        .read(groupActionsProvider)
        .addExpense(
          groupId: widget.groupId,
          title: _title,
          paidByMemberId: _payer!,
          shares: shares,
          expenseId: _editing?.id,
          createdAt: _editing?.createdAt,
          expectedUpdatedAt: _editing?.updatedAt,
          source: _source,
          items: (expenseId) => [
            for (final l in lines)
              ExpenseItem(
                id: _uuid.v4(),
                expenseId: expenseId,
                name: l.name,
                quantity: l.quantity,
                lineTotal: l.lineTotal,
                discount: l.discount,
                everyone: assign[l.id]?.everyone ?? false,
                restToEveryone: assign[l.id]?.restToEveryone ?? false,
                pieces: assign[l.id]?.pieces ?? const {},
              ),
          ],
        );
  }

  static List<MergeLine> _mergeView(
    List<AssignLine> lines,
    Map<String, LineAssignment> assign,
  ) => [
    for (final l in lines)
      MergeLine(
        name: l.name,
        quantity: l.quantity,
        lineTotal: l.lineTotal,
        a: assign[l.id] ?? LineAssignment.none,
      ),
  ];

  /// After a conflict: the server's latest copy of the expense with this
  /// person's changes merged in, or null when that can't be done safely.
  Future<(List<AssignLine>, Map<String, LineAssignment>, AssignmentResult)?>
  _mergeLatest(
    List<AssignLine> lines,
    Map<String, LineAssignment> assign,
  ) async {
    final original = _original;
    final id = _editing?.id;
    if (original == null || id == null) return null;
    final GroupDetail? fresh;
    try {
      fresh = await ref.read(groupDetailProvider(widget.groupId).future);
    } on Exception {
      return null;
    }
    final expense = fresh?.expenses.where((e) => e.id == id).firstOrNull;
    if (fresh == null || expense == null || expense.updatedAt == null) {
      return null;
    }
    final items = fresh.itemsOf(id);
    final latest = [
      for (final i in items)
        MergeLine(
          name: i.name,
          quantity: i.quantity,
          lineTotal: i.lineTotal,
          a: i.assignment,
        ),
    ];
    final mergedAssign = AssignmentMerge.merge(
      original: original,
      mine: _mergeView(lines, assign),
      latest: latest,
    );
    if (mergedAssign == null) return null;
    // Keep someone else's change of payer or title unless this person
    // changed it too, in which case don't guess.
    final payer = AssignmentMerge.field(
      _originalPayer,
      _payer,
      expense.paidByMemberId,
    );
    final title = AssignmentMerge.field(_originalTitle, _title, expense.title);
    if (!payer.ok || !title.ok) return null;

    final nextLines = [for (final i in items) AssignLine.fromItem(i)];
    final nextAssign = {
      for (var k = 0; k < items.length; k++) items[k].id: mergedAssign[k],
    };
    final result = AssignmentCalculator.calculate(
      lines: nextLines.map((l) => l.receiptLine).toList(),
      assignments: nextAssign,
      members: _memberIds(fresh),
      receiptTotal: _receiptTotal,
    );
    _editing = expense;
    _original = latest;
    _originalPayer = expense.paidByMemberId;
    _originalTitle = expense.title;
    _payer = payer.value;
    _title = title.value ?? _title;
    if (mounted) {
      setState(() {
        _lines = nextLines.map((l) => l.copy()).toList();
        _assign = Map.of(nextAssign);
      });
    }
    return (nextLines, nextAssign, result);
  }

  void _select(String id) => setState(() {
    _selected = id;
    _over = null;
    _leaving = false;
    if (_notice?.undo == null) _notice = null;
  });

  void _askLeave() => setState(() {
    _leaving = true;
    _over = null;
    _notice = null;
  });

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(groupDetailProvider(widget.groupId));
    final d = detailAsync.value;
    if (d == null || d.members.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Přiřazení položek')),
        body: Center(
          child: detailAsync.isLoading
              ? const CircularProgressIndicator()
              : const Text('Skupina nebyla nalezena.'),
        ),
      );
    }
    _init(d);

    final members = _memberIds(d);
    final result = AssignmentCalculator.calculate(
      lines: _lines.map((l) => l.receiptLine).toList(),
      assignments: _assign,
      members: members,
      receiptTotal: _receiptTotal,
    );

    return PopScope(
      canPop: !_hasWork,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askLeave();
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _header(),
              _progress(result),
              Expanded(child: _list(d, members, result)),
              _bottomPanel(d, members, result),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Zpět',
            onPressed: _hasWork ? _askLeave : () => context.pop(),
            icon: const Icon(LucideIcons.chevronLeft, size: 24),
          ),
          Expanded(
            child: GestureDetector(
              onTap: _renameReceipt,
              child: Text(
                _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          TextButton.icon(
            onPressed: _hasWork ? _reset : null,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.ink,
              disabledForegroundColor: AppColors.disabledText,
              minimumSize: const Size(44, 44),
            ),
            icon: const Icon(LucideIcons.rotateCcw, size: 18),
            label: const Text(
              'Začít znovu',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _renameReceipt() async {
    final title = await askText(
      context,
      title: 'Název výdaje',
      initialValue: _title,
      confirmLabel: 'Uložit',
    );
    if (title != null && mounted) setState(() => _title = title);
  }

  Widget _progress(AssignmentResult result) {
    final open = result.openLineIds.isNotEmpty || _lines.isEmpty;
    final done = _lines.length - result.openLineIds.length;
    final pct = result.grandMinor > 0
        ? (result.grandMinor - result.openMinor) / result.grandMinor
        : 0.0;
    final diff = result.differenceMinor;
    final color = open ? AppColors.ink : AppColors.emeraldDark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  open ? '$done z ${_lines.length} rozděleno' : 'Vše rozděleno',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: open
                          ? 'zbývá ${_kcMinor(result.openMinor)}'
                          : _kcMinor(result.grandMinor),
                    ),
                    if (diff != 0)
                      TextSpan(
                        text: diff > 0
                            ? ' · rozdíl +${_kcMinor(diff)}'
                            : ' · sleva −${_kcMinor(-diff)}',
                        style: const TextStyle(color: AppColors.amber),
                      ),
                  ],
                ),
                style: AppFonts.money(size: 12, color: color),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pct.clamp(0, 1).toDouble(),
              minHeight: 8,
              backgroundColor: AppColors.track,
              color: AppColors.emerald,
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(GroupDetail d, List<String> members, AssignmentResult result) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      children: [
        for (final line in _lines) ...[
          AssignLineRow(
            line: line,
            assignment: _a(line.id),
            split: result.lines[line.id]!,
            members: members,
            selected: _selected,
            everyoneSelected: _selected == _everyone,
            nameOf: (id) => displayName(d, id),
            onTap: () => _tap(d, line),
            onEdit: () => _editLine(line),
            onMinus: () => _minus(line),
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(
          height: 52,
          child: OutlinedButton.icon(
            onPressed: _addLine,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.ink,
              side: const BorderSide(color: AppColors.outline),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(LucideIcons.plus, size: 18),
            label: const Text(
              'Přidat položku',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _bottomPanel(
    GroupDetail d,
    List<String> members,
    AssignmentResult result,
  ) {
    final allSel = _selected == _everyone;
    final open = result.openLineIds.isNotEmpty || _lines.isEmpty;
    final overLine = _over == null
        ? null
        : _lines.where((l) => l.id == _over!.lineId).firstOrNull;
    final compact = members.length + 1 > 6;
    final columns = compact ? 4 : 3;

    String hint;
    if (allSel) {
      hint = 'Klepni na položky, které platí všichni rovným dílem.';
    } else if (_selected == d.me?.id) {
      hint = 'Klepni jednou za každý kus, co jsi měl(a).';
    } else {
      hint =
          'Klepni jednou za každý kus, co měl(a) ${displayName(d, _selected)}.';
    }

    String unassignedLabel = '';
    if (_lines.isEmpty) {
      unassignedLabel = 'Účtenka nemá žádné položky';
    } else if (result.openLineIds.length == 1) {
      final line = _lines.firstWhere((l) => l.id == result.openLineIds.first);
      unassignedLabel = line.lineTotal > 0
          ? 'Zbývá ${line.name} · ${_kcMinor(result.openMinor)}'
          : 'Doplň cenu: ${line.name}';
    } else if (result.openLineIds.length > 1) {
      final n = result.openLineIds.length;
      unassignedLabel =
          '${n < 5 ? 'Zbývají $n položky' : 'Zbývá $n položek'}'
          ' · ${_kcMinor(result.openMinor)}';
    }

    final people = [_everyone, ...members];

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.slip,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_leaving) ...[
                ChoiceNotice(
                  message: 'Odejít a zahodit rozdělení této účtenky?',
                  first: AppButton(
                    label: 'Zahodit',
                    kind: AppButtonKind.danger,
                    height: 44,
                    onPressed: () => context.pop(),
                  ),
                  second: AppButton(
                    label: 'Zůstat',
                    kind: AppButtonKind.primary,
                    height: 44,
                    onPressed: () => setState(() => _leaving = false),
                  ),
                ),
                const SizedBox(height: 8),
              ] else if (overLine != null) ...[
                ChoiceNotice(
                  message:
                      'Všech ${overLine.quantity}\u00A0ks položky '
                      '${overLine.name} už je rozdaných. Přidat další kus '
                      '(${displayName(d, _over!.memberId)})? Pak se rozdělí '
                      'poměrně a ostatním klesne cena.',
                  first: AppButton(
                    label: 'Ano, dělit',
                    kind: AppButtonKind.primary,
                    height: 44,
                    onPressed: () => _confirmOver(d),
                  ),
                  second: AppButton(
                    label: 'Nechat',
                    kind: AppButtonKind.outline,
                    height: 44,
                    onPressed: () => setState(() => _over = null),
                  ),
                ),
                const SizedBox(height: 8),
              ] else if (_notice != null) ...[
                UndoNotice(
                  text: _notice!.text,
                  onUndo: _notice!.undo == null ? null : _undo,
                ),
                const SizedBox(height: 8),
              ],
              if (allSel || !_hasWork) ...[
                Text(
                  hint,
                  style: const TextStyle(fontSize: 13, color: AppColors.body),
                ),
                const SizedBox(height: 8),
              ],
              LayoutBuilder(
                builder: (context, constraints) {
                  final width =
                      (constraints.maxWidth - (columns - 1) * 6) / columns;
                  return Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final id in people)
                        SizedBox(
                          width: width,
                          child: PersonButton(
                            name: id == _everyone
                                ? 'Všichni'
                                : displayName(d, id),
                            share: id == _everyone
                                ? null
                                : _kcMinor(result.shares[id] ?? 0),
                            selected: id == _selected,
                            compact: compact,
                            onTap: () => _select(id),
                          ),
                        ),
                    ],
                  );
                },
              ),
              if (open) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        unassignedLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.amber,
                        ),
                      ),
                    ),
                    if (result.openMinor > 0)
                      AppButton(
                        label: 'Zbytek všem',
                        kind: AppButtonKind.ghost,
                        height: 44,
                        onPressed: () => _restToAll(result),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  PayerButton(
                    name: displayName(d, _payer!),
                    onTap: () => _pickPayer(d),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AppButton(
                      label: 'Zkontrolovat',
                      onPressed: !result.canSave || _saving
                          ? null
                          : () => _openSummary(d, result),
                      trailing: Text(
                        _kcMinor(result.grandMinor),
                        style: AppFonts.money(
                          size: 16,
                          color: result.canSave && !_saving
                              ? Colors.white
                              : AppColors.mutedStrong,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
