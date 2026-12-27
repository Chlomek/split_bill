import 'package:material_ui/material_ui.dart';
import '../../../core/config/theme.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../../core/utils/assignment_calculator.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/split_calculator.dart';

/// What the person chose in [AssignSummarySheet].
enum SummaryAction { save, addMissingLine }

/// "Kdo ti kolik pošle": final amounts before saving. Returns a
/// [SummaryAction], or null when closed.
class AssignSummarySheet extends StatelessWidget {
  final AssignmentResult result;
  final List<String> members;
  final String payer;
  final String? meId;
  final String Function(String id) nameOf;

  const AssignSummarySheet({
    super.key,
    required this.result,
    required this.members,
    required this.payer,
    required this.meId,
    required this.nameOf,
  });

  String _kc(int minor) =>
      CurrencyFormatter.compact(SplitCalculator.fromMinor(minor));

  @override
  Widget build(BuildContext context) {
    final diff = result.differenceMinor;
    final payerIsMe = payer == meId;
    final rows = members.where((m) => (result.shares[m] ?? 0) > 0).toList();

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            title: payerIsMe
                ? 'Kdo ti kolik pošle'
                : 'Kdo kolik posílá · platil(a) ${nameOf(payer)}',
          ),
          const SizedBox(height: 8),
          if (diff > 0) ...[
            AmberNotice(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        const TextSpan(text: 'Na účtence je o '),
                        TextSpan(
                          text: _kc(diff),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const TextSpan(
                          text:
                              ' víc než v položkách. Bereme to jako spropitné '
                              'a dělí se podle útraty. Chybí-li položka, '
                              'doplň ji.',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () =>
                        Navigator.of(context).pop(SummaryAction.addMissingLine),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.amberText,
                      backgroundColor: AppColors.slip,
                      side: const BorderSide(color: AppColors.amberStrong),
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Chybí položka za ${_kc(diff)}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ] else if (diff < 0) ...[
            AmberNotice(
              child: Text(
                'Sleva na celý nákup ${_kc(-diff)} se dělí podle útraty, '
                'každému podle toho, co měl.',
              ),
            ),
            const SizedBox(height: 14),
          ],
          Slip(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final m in rows) ...[
                  LeaderRow(
                    label: Text(
                      m == payer
                          ? (m == meId
                                ? 'Tvůj díl'
                                : '${nameOf(m)} · platil(a)')
                          : (payerIsMe
                                ? '${nameOf(m)} ti pošle'
                                : (m == meId
                                      ? 'Ty pošleš'
                                      : '${nameOf(m)} pošle')),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    amount: _kc(result.shares[m]!),
                    amountStyle: AppFonts.money(
                      color: m == payer ? AppColors.muted : AppColors.emerald,
                    ),
                  ),
                  if (m == payer || result.differenceShares[m] != null)
                    Text(
                      [
                        if (m == payer) 'už zaplaceno',
                        if (result.differenceShares[m] != null)
                          diff > 0
                              ? 'vč. ${_kc(result.differenceShares[m]!)} spropitného'
                              : 'po slevě ${_kc(-result.differenceShares[m]!)}',
                      ].join(' · '),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.muted,
                      ),
                    ),
                  const SizedBox(height: 9),
                ],
                if (result.openMinor > 0) ...[
                  LeaderRow(
                    label: Text(
                      'Nerozděleno · zatím platí '
                      '${payerIsMe ? 'ty' : nameOf(payer)}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppColors.muted,
                      ),
                    ),
                    amount: _kc(result.openMinor),
                    amountStyle: AppFonts.money(color: AppColors.muted),
                  ),
                  const Text(
                    'Ostatní si své položky doplní později.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                  const SizedBox(height: 9),
                ],
                const DashedRule(),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        diff > 0
                            ? 'Celkem vč. spropitného ${_kc(diff)}'
                            : 'Celkem',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                    Text(
                      _kc(result.grandMinor),
                      style: AppFonts.money(size: 18),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              AppButton(
                label: 'Upravit',
                kind: AppButtonKind.ghost,
                onPressed: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppButton(
                  label: 'Uložit výdaj',
                  onPressed: () =>
                      Navigator.of(context).pop(SummaryAction.save),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
