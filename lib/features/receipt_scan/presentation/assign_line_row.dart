import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/config/theme.dart';
import '../../../core/utils/assignment_calculator.dart';
import '../../../core/utils/currency_formatter.dart';
import 'assign_line.dart';

/// One receipt line on the assignment screen: its state, who had it, and
/// the price. A tap gives a piece to the selected person, a long press
/// edits the line.
class AssignLineRow extends StatelessWidget {
  final AssignLine line;
  final LineAssignment assignment;
  final LineSplit split;
  final List<String> members;

  /// The member picked in the bottom panel; ignored in the "Všichni" mode.
  final String selected;
  final bool everyoneSelected;
  final String Function(String memberId) nameOf;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onMinus;

  const AssignLineRow({
    super.key,
    required this.line,
    required this.assignment,
    required this.split,
    required this.members,
    required this.selected,
    required this.everyoneSelected,
    required this.nameOf,
    required this.onTap,
    required this.onEdit,
    required this.onMinus,
  });

  String _kc(double crowns) => CurrencyFormatter.compact(crowns);

  @override
  Widget build(BuildContext context) {
    final a = assignment;
    final takers = a.takers(members);
    final hasPrice = line.lineTotal > 0;
    final qty = line.quantity < 1 ? 1 : line.quantity;

    var summaryColor = AppColors.muted;
    var summaryBold = false;
    String summary;
    if (!hasPrice) {
      summary = 'Doplň cenu · podrž řádek';
      summaryColor = AppColors.amber;
      summaryBold = true;
    } else if (a.everyone || (takers.isEmpty && a.restToEveryone)) {
      summary =
          'Všichni rovným dílem · ${_kc(line.lineTotal / members.length)} / os';
    } else if (takers.isEmpty) {
      summary = 'Nikdo';
      summaryColor = AppColors.amber;
      summaryBold = true;
    } else if (qty == 1) {
      summary =
          takers.map((m) => nameOf(m)).join(', ') +
          (takers.length > 1
              ? ' · ${_kc(line.lineTotal / takers.length)} / os'
              : '');
    } else {
      summary = takers.map((m) => '${nameOf(m)} ${a.piecesOf(m)}×').join(' · ');
    }

    final open = split.open > 0.001 || !hasPrice;
    final full = split.open >= line.lineTotal * 100 - 1;
    final state = !hasPrice || (open && full)
        ? _RowState.open
        : (open ? _RowState.partial : _RowState.done);

    String tail = '';
    var tailColor = AppColors.amber;
    if (state == _RowState.partial) {
      tail = 'zbývá ${split.openPieces}\u00A0ks';
    } else if (split.proportional) {
      tail = 'poměrně · ${a.taps}/$qty';
    } else if (a.restToEveryone &&
        !a.everyone &&
        takers.isNotEmpty &&
        a.taps < qty) {
      tail = 'zbytek všem';
      tailColor = AppColors.muted;
    }

    final mineCount = everyoneSelected
        ? (a.everyone ? 1 : 0)
        : (a.everyone ? 0 : a.piecesOf(selected));
    final mine = mineCount > 0;
    final mineLabel = everyoneSelected
        ? '÷${members.length}'
        : (qty > 1
              ? '$mineCount×'
              : (takers.length > 1 ? '1/${takers.length}' : '1×'));

    // Shown after who had it; cut off at the end when the line is too long.
    final qtyParts = [
      if (qty > 1) '$qty × ${_kc(line.lineTotal / qty)}',
      if (line.discount > 0.005) 'sleva −${_kc(line.discount)}',
    ];

    final pct = hasPrice
        ? (1 - split.open / math.max(1, line.lineTotal * 100)).clamp(0.0, 1.0)
        : 0.0;

    return Semantics(
      button: true,
      label:
          '${line.name}, ${_kc(line.lineTotal)}. $summary. '
          '${everyoneSelected ? 'Klepnutím přepneš placení všemi.' : 'Klepnutím přidáš kus.'} '
          'Podržením upravíš.',
      child: Material(
        color: state == _RowState.done && !mine
            ? AppColors.doneFill
            : AppColors.slip,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: mine
                ? AppColors.ink
                : (state == _RowState.done
                      ? AppColors.line
                      : AppColors.amberLine),
            width: mine || state != _RowState.done ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: 68,
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: onTap,
                  onLongPress: onEdit,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
                    child: Row(
                      children: [
                        // The selected person's count takes the state
                        // dot's place, so the name keeps its room.
                        if (mine)
                          _MineBadge(label: mineLabel)
                        else
                          _StateDot(state: state, progress: pct),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // The name gets the whole first line; pieces
                              // and discount go with who had it below. Both
                              // shrink a little before they get cut.
                              _ShrinkToFit(
                                minFactor: 0.8,
                                span: (f) => TextSpan(
                                  text: line.name,
                                  style: TextStyle(
                                    fontSize: 15 * f,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              _ShrinkToFit(
                                minFactor: 0.85,
                                span: (f) => TextSpan(
                                  style: TextStyle(
                                    fontSize: 13 * f,
                                    color: summaryColor,
                                    fontWeight: summaryBold
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                  children: [
                                    TextSpan(text: summary),
                                    if (qtyParts.isNotEmpty)
                                      TextSpan(
                                        text: ' · ${qtyParts.join(' · ')}',
                                        style: AppFonts.money(
                                          size: 12 * f,
                                          weight: FontWeight.w400,
                                          color: AppColors.muted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(_kc(line.lineTotal), style: AppFonts.money()),
                            if (tail.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                tail,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: tailColor,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (mine)
                Padding(
                  padding: const EdgeInsets.only(right: 10, left: 2),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: IconButton(
                      tooltip: everyoneSelected
                          ? 'Zrušit placení všemi: ${line.name}'
                          : 'Ubrat kus: ${line.name}',
                      onPressed: onMinus,
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.slip,
                        side: const BorderSide(color: AppColors.outline),
                      ),
                      icon: const Icon(LucideIcons.minus, size: 16),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _RowState { open, partial, done }

/// How much of a line the selected person has ("2×", "1/3", "÷4"), shown
/// where the status circle normally is.
class _MineBadge extends StatelessWidget {
  final String label;

  const _MineBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 30),
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.ink,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Text(
        label,
        style: AppFonts.money(size: 13, color: AppColors.slip),
      ),
    );
  }
}

/// One line of text that shrinks down to [minFactor] of its size to fit,
/// and only then ends with "…". [span] builds the text at a given factor.
class _ShrinkToFit extends StatelessWidget {
  final InlineSpan Function(double factor) span;
  final double minFactor;

  const _ShrinkToFit({required this.span, required this.minFactor});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        var factor = 1.0;
        while (factor > minFactor) {
          final painter = TextPainter(
            text: TextSpan(style: base, children: [span(factor)]),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          if (painter.width <= constraints.maxWidth) break;
          factor = math.max(minFactor, factor - 0.05);
        }
        return Text.rich(
          span(factor),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      },
    );
  }
}

/// Status circle of a line: dashed amber (open), amber arc (partly split),
/// green check (done).
class _StateDot extends StatelessWidget {
  final _RowState state;
  final double progress;

  const _StateDot({required this.state, required this.progress});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 26,
      height: 26,
      child: CustomPaint(
        painter: _DotPainter(state, progress),
        child: state == _RowState.done
            ? const Icon(LucideIcons.check, size: 14, color: Colors.white)
            : null,
      ),
    );
  }
}

class _DotPainter extends CustomPainter {
  final _RowState state;
  final double progress;

  _DotPainter(this.state, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final r = size.width / 2 - 0.75;
    final rect = Rect.fromCircle(center: centre, radius: r);
    switch (state) {
      case _RowState.done:
        canvas.drawCircle(centre, r + 0.75, Paint()..color = AppColors.emerald);
      case _RowState.partial:
        canvas.drawCircle(centre, r, Paint()..color = const Color(0xFFF3E6C8));
        canvas.drawArc(
          rect,
          -math.pi / 2,
          2 * math.pi * progress,
          true,
          Paint()..color = AppColors.amberStrong,
        );
        canvas.drawCircle(
          centre,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = AppColors.amberStrong,
        );
      case _RowState.open:
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = AppColors.amberStrong;
        const dashes = 12;
        for (var i = 0; i < dashes; i++) {
          final start = i * 2 * math.pi / dashes;
          canvas.drawArc(rect, start, math.pi / dashes, false, paint);
        }
    }
  }

  @override
  bool shouldRepaint(_DotPainter old) =>
      old.state != state || old.progress != progress;
}
