import 'package:material_ui/material_ui.dart';
import '../../../core/config/theme.dart';
import '../../../core/ui/receipt_widgets.dart';
import '../../../core/utils/currency_formatter.dart';
import 'assign_line.dart';

/// Edit a line's name, piece count and line total; or delete it. Returns
/// true when the line should be deleted.
class EditLineSheet extends StatefulWidget {
  final AssignLine line;
  final VoidCallback onChanged;

  const EditLineSheet({super.key, required this.line, required this.onChanged});

  @override
  State<EditLineSheet> createState() => _EditLineSheetState();
}

class _EditLineSheetState extends State<EditLineSheet> {
  late final _name = TextEditingController(text: widget.line.name);
  late final _qty = TextEditingController(text: '${widget.line.quantity}');
  late final _price = TextEditingController(
    text: widget.line.lineTotal > 0
        ? CurrencyFormatter.compact(
            widget.line.lineTotal,
          ).replaceAll(' Kč', '').replaceAll(' ', '').replaceAll(' ', '')
        : '',
  );

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    _price.dispose();
    super.dispose();
  }

  void _apply() {
    final line = widget.line;
    final name = _name.text.trim();
    if (name.isNotEmpty) line.name = name;
    final qty = int.tryParse(_qty.text.trim());
    if (qty != null && qty >= 1) line.quantity = qty;
    final price = CurrencyFormatter.tryParse(_price.text);
    if (price != null && price >= 0) {
      if ((price - line.lineTotal).abs() > 0.004) line.discount = 0;
      line.lineTotal = price;
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHeader(title: 'Upravit položku'),
        const SizedBox(height: 8),
        const FieldLabel('Název'),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => _apply(),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FieldLabel('Kusů'),
                  TextField(
                    controller: _qty,
                    keyboardType: TextInputType.number,
                    style: AppFonts.money(size: 16, weight: FontWeight.w400),
                    onChanged: (_) => _apply(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FieldLabel('Cena celkem (Kč)'),
                  TextField(
                    controller: _price,
                    autofocus: widget.line.lineTotal <= 0,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: AppFonts.money(size: 16, weight: FontWeight.w400),
                    onChanged: (_) => _apply(),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (widget.line.discount > 0.005) ...[
          const SizedBox(height: 8),
          Text(
            'Včetně slevy −${CurrencyFormatter.compact(widget.line.discount)}',
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            AppButton(
              label: 'Smazat řádek',
              kind: AppButtonKind.danger,
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppButton(
                label: 'Hotovo',
                kind: AppButtonKind.primary,
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
