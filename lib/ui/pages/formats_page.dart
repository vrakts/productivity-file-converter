import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../../core/formats.dart';
import '../format_style.dart';
import '../shell.dart';

class FormatsPage extends StatelessWidget {
  const FormatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return PageFrame(
      title: s.formatsTitle,
      subtitle: s.formatsIntro,
      children: [
        for (final c in FormatCategory.values) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10, top: 6),
            child: Row(children: [
              Icon(categoryIcon(c), size: 20, color: scheme.primary),
              const SizedBox(width: 8),
              Text(s.category(c), style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
          LayoutBuilder(builder: (context, constraints) {
            final cols = constraints.maxWidth > 860 ? 3 : (constraints.maxWidth > 520 ? 2 : 1);
            final width = (constraints.maxWidth - (cols - 1) * 12) / cols;
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final f in DocFormat.values.where((f) => f.category == c))
                SizedBox(width: width, child: _FormatCard(format: f)),
            ]);
          }),
          const SizedBox(height: 18),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.enginesTitle, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              _Engine(icon: Icons.memory_rounded, title: s.engineBuiltin, body: s.engineBuiltinDesc),
              const SizedBox(height: 12),
              _Engine(icon: Icons.precision_manufacturing_outlined, title: s.engineLo, body: s.engineLoDesc),
              const SizedBox(height: 12),
              _Engine(icon: Icons.document_scanner_outlined, title: s.ocrTitle, body: s.ocrNote),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, size: 18, color: scheme.outline),
                const SizedBox(width: 8),
                Expanded(child: Text(s.legacyNote, style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant))),
              ]),
            ]),
          ),
        ),
      ],
    );
  }
}

class _FormatCard extends StatelessWidget {
  const _FormatCard({required this.format});
  final DocFormat format;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          FormatBadge(format: format, size: 36),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(format.description, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(format.aliases.map((e) => '.$e').join('  '), style: text.bodySmall?.copyWith(color: scheme.outline)),
            ]),
          ),
          if (format.isOpenFormat)
            Tooltip(
              message: s.openFormat,
              child: Icon(Icons.lock_open_rounded, size: 18, color: scheme.tertiary),
            ),
        ]),
      ),
    );
  }
}

class _Engine extends StatelessWidget {
  const _Engine({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(10)),
        child: Icon(icon, size: 20, color: scheme.onPrimaryContainer),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(body, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        ]),
      ),
    ]);
  }
}
