import 'package:material_ui/material_ui.dart';
import '../config/theme.dart';
import 'receipt_widgets.dart';

/// Asks before something that can't be undone. Returns whether it was
/// confirmed; closing the sheet counts as no.
Future<bool> askConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool showClose = false,
}) async {
  final confirmed = await showPaperSheet<bool>(
    context,
    (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(title: title, showClose: showClose),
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
  return confirmed ?? false;
}

/// Asks for one line of text. Returns it trimmed, or null when it was left
/// empty or the sheet was closed.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? hint,
  String? initialValue,
}) async {
  final controller = TextEditingController(text: initialValue);
  final value = await showPaperSheet<String>(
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
          onSubmitted: (v) => Navigator.of(context).pop(v),
          decoration: InputDecoration(hintText: hint),
        ),
        const SizedBox(height: 16),
        AppButton(
          label: confirmLabel,
          onPressed: () => Navigator.of(context).pop(controller.text),
        ),
      ],
    ),
  );
  final trimmed = value?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}
