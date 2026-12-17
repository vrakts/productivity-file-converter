import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../../core/formats.dart';
import '../format_style.dart';

/// A compact button that opens a menu of target formats grouped by kind.
class TargetPicker extends StatelessWidget {
  const TargetPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.exclude,
    this.enabled = true,
    this.hint,
  });

  final DocFormat? value;
  final ValueChanged<DocFormat> onChanged;
  final DocFormat? exclude;
  final bool enabled;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final items = <PopupMenuEntry<DocFormat>>[];
    for (final c in FormatCategory.values) {
      final formats = DocFormat.values.where((f) => f.category == c && f != exclude).toList();
      if (formats.isEmpty) continue;
      if (items.isNotEmpty) items.add(const PopupMenuDivider(height: 8));
      items.add(PopupMenuItem<DocFormat>(
        enabled: false,
        height: 28,
        child: Text(s.category(c).toUpperCase(),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1.1, color: scheme.outline)),
      ));
      for (final f in formats) {
        items.add(PopupMenuItem<DocFormat>(
          value: f,
          height: 40,
          child: Row(children: [
            Icon(f.icon, size: 20, color: f.color),
            const SizedBox(width: 12),
            Text(f.label, style: TextStyle(fontWeight: f == value ? FontWeight.w700 : FontWeight.w500)),
            const SizedBox(width: 6),
            Text('.${f.extension}', style: TextStyle(color: scheme.outline, fontSize: 12)),
            if (f == value) ...[const Spacer(), Icon(Icons.check, size: 18, color: scheme.primary)],
          ]),
        ));
      }
    }

    final v = value;
    return PopupMenuButton<DocFormat>(
      enabled: enabled,
      tooltip: '',
      position: PopupMenuPosition.under,
      onSelected: onChanged,
      itemBuilder: (_) => items,
      constraints: const BoxConstraints(minWidth: 220, maxHeight: 520),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: v == null ? scheme.surfaceContainerHighest : v.color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: v == null ? scheme.outlineVariant : v.color.withValues(alpha: 0.55)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (v != null) Icon(v.icon, size: 18, color: v.color),
          if (v != null) const SizedBox(width: 8),
          Text(
            v?.label ?? hint ?? '—',
            style: TextStyle(
                fontWeight: FontWeight.w700,
                color: enabled ? (v?.color ?? scheme.onSurfaceVariant) : scheme.outline),
          ),
          const SizedBox(width: 4),
          Icon(Icons.expand_more, size: 18, color: enabled ? scheme.onSurfaceVariant : scheme.outline),
        ]),
      ),
    );
  }
}
