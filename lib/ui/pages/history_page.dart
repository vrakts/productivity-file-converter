import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../app/strings.dart';
import '../../core/formats.dart';
import '../format_style.dart';
import '../shell.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final history = AppScope.of(context).history;
    final scheme = Theme.of(context).colorScheme;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return ListenableBuilder(
      listenable: history,
      builder: (context, _) => PageFrame(
        title: s.navHistory,
        subtitle: s.historyNote,
        trailing: history.entries.isEmpty
            ? null
            : TextButton.icon(
                onPressed: history.clear,
                icon: const Icon(Icons.delete_outline),
                label: Text(s.clearHistory),
              ),
        children: [
          if (history.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 64),
              child: Column(children: [
                Icon(Icons.history_toggle_off, size: 56, color: scheme.outlineVariant),
                const SizedBox(height: 12),
                Text(s.historyEmpty, style: TextStyle(color: scheme.outline)),
              ]),
            )
          else
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final (i, e) in history.entries.indexed) ...[
                  if (i > 0) Divider(height: 1, indent: 72, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                  ListTile(
                    leading: e.from == null
                        ? CircleAvatar(
                            backgroundColor: scheme.secondaryContainer,
                            child: Icon(Icons.merge_type, color: scheme.onSecondaryContainer))
                        : FormatBadge(format: e.from!, size: 30),
                    title: Text(e.inputName, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      e.success
                          ? '→ ${e.outputName} · ${formatBytes(e.outputSize)} · ${e.engine}'
                          : s.errorPrefix(e.error ?? ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: e.success ? null : scheme.error),
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Icon(e.success ? Icons.check_circle : Icons.error_outline,
                            size: 18, color: e.success ? e.to.color : scheme.error),
                        const SizedBox(height: 2),
                        Text(_time(e.time, locale), style: Theme.of(context).textTheme.labelSmall),
                      ],
                    ),
                  ),
                ],
              ]),
            ),
        ],
      ),
    );
  }

  static String _time(DateTime t, String locale) {
    String two(int v) => v.toString().padLeft(2, '0');
    final now = DateTime.now();
    final sameDay = now.year == t.year && now.month == t.month && now.day == t.day;
    final time = '${two(t.hour)}:${two(t.minute)}';
    return sameDay ? time : '${two(t.day)}/${two(t.month)}/${t.year} $time';
  }
}
