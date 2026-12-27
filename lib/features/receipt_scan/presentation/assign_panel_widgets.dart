import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/config/theme.dart';
import '../../../core/ui/receipt_widgets.dart';

/// An amber question with two buttons side by side.
class ChoiceNotice extends StatelessWidget {
  final String message;
  final Widget first;
  final Widget second;

  const ChoiceNotice({
    super.key,
    required this.message,
    required this.first,
    required this.second,
  });

  @override
  Widget build(BuildContext context) {
    return AmberNotice(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: first),
              const SizedBox(width: 8),
              Expanded(child: second),
            ],
          ),
        ],
      ),
    );
  }
}

/// Dark bar saying what the last tap did, with "Zpět" when it can be undone.
class UndoNotice extends StatelessWidget {
  final String text;
  final VoidCallback? onUndo;

  const UndoNotice({super.key, required this.text, this.onUndo});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
        decoration: BoxDecoration(
          color: AppColors.ink,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: AppColors.slip,
                  ),
                ),
              ),
            ),
            if (onUndo != null)
              TextButton(
                onPressed: onUndo,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.mintBright,
                ),
                child: const Text(
                  'Zpět',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Who paid the bill; opens the picker.
class PayerButton extends StatelessWidget {
  final String name;
  final VoidCallback onTap;

  const PayerButton({super.key, required this.name, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.slip,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.outline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          height: 54,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Zaplatil(a)',
                      style: TextStyle(fontSize: 11, color: AppColors.muted),
                    ),
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
                const Icon(LucideIcons.chevronDown, size: 14),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A person (or "Všichni") in the bar at the bottom of the screen.
class PersonButton extends StatelessWidget {
  final String name;

  /// What this person pays so far; null for the "Všichni" button.
  final String? share;
  final bool selected;

  /// Many people: show two letters instead of the name.
  final bool compact;
  final VoidCallback onTap;

  const PersonButton({
    super.key,
    required this.name,
    required this.share,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isAll = share == null;
    final label = isAll || !compact
        ? name
        : name.characters.take(2).toString().toUpperCase();
    final sub = isAll ? 'rovným dílem' : share!;

    return Semantics(
      selected: selected,
      button: true,
      label: isAll ? 'Všichni rovným dílem' : '$name, $sub',
      child: Material(
        color: selected ? AppColors.ink : AppColors.slip,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: selected ? AppColors.ink : AppColors.outline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: SizedBox(
            height: 46,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.slip : AppColors.ink,
                    ),
                  ),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        (isAll
                                ? const TextStyle(fontSize: 12)
                                : AppFonts.money(
                                    size: 12,
                                    weight: FontWeight.w400,
                                  ))
                            .copyWith(
                              color: selected
                                  ? const Color(0xFFCFCABE)
                                  : AppColors.muted,
                            ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
