import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../app/strings.dart';
import '../../core/doc_model.dart';
import '../../core/formats.dart';
import '../../app/jobs.dart';
import '../format_style.dart';

/// Shows what the converter reads from a file before converting it.
Future<void> showPreview(BuildContext context, FileJob job) {
  return showDialog(
    context: context,
    builder: (context) => _PreviewDialog(job: job),
  );
}

class _PreviewDialog extends StatefulWidget {
  const _PreviewDialog({required this.job});
  final FileJob job;

  @override
  State<_PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<_PreviewDialog> {
  late final Future<DocModel> _model;

  @override
  void initState() {
    super.initState();
    final converter = AppScope.of(context).converter;
    _model = widget.job.legacy
        ? Future.error(S.of(context).legacyNeedsLo)
        : converter.read(widget.job.bytes, widget.job.name, widget.job.source);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 820, maxHeight: size.height * 0.88),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
            child: Row(children: [
              FormatBadge(format: widget.job.source, label: widget.job.sourceExtension, size: 34),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.previewTitle, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(widget.job.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: s.close),
            ]),
          ),
          const Divider(height: 1),
          Flexible(
            child: FutureBuilder<DocModel>(
              future: _model,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()));
                }
                if (snap.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(s.errorPrefix('${snap.error}'),
                        style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  );
                }
                return _ModelView(model: snap.data!);
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _ModelView extends StatelessWidget {
  const _ModelView({required this.model});
  final DocModel model;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final blocks = model.allBlocks.toList();
    final paragraphs = blocks.where((b) => b is ParagraphBlock || b is ListItemBlock).length;
    final tables = blocks.whereType<TableBlock>().length;
    if (model.isEmpty) {
      return Padding(padding: const EdgeInsets.all(32), child: Text(s.emptyDocument));
    }

    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(s.previewStats(model.sections.length, paragraphs, tables),
            style: text.labelMedium?.copyWith(color: scheme.outline)),
      ),
    ];
    var budget = 400; // Keep the preview light for huge files.
    for (final (i, sec) in model.sections.indexed) {
      if (budget <= 0) break;
      if (sec.kind != SectionKind.page) {
        children.add(Container(
          margin: const EdgeInsets.only(top: 12, bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(8)),
          child: Text('${sec.kind == SectionKind.sheet ? s.sheet : s.slide} ${i + 1}: ${sec.name ?? ''}',
              style: text.labelLarge?.copyWith(color: scheme.onSecondaryContainer)),
        ));
      }
      for (final b in sec.blocks) {
        if (budget-- <= 0) break;
        children.add(_block(context, b));
      }
      if (sec.notes != null) {
        children.add(Text(sec.notes!, style: text.bodySmall?.copyWith(fontStyle: FontStyle.italic)));
      }
    }
    return ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 24), shrinkWrap: true, children: children);
  }

  Widget _block(BuildContext context, DocBlock b) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    switch (b) {
      case HeadingBlock h:
        final style = switch (h.level) {
          0 || 1 => text.headlineSmall,
          2 => text.titleLarge,
          _ => text.titleMedium,
        };
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 4),
          child: Text.rich(_spans(h.runs), style: style?.copyWith(fontWeight: FontWeight.w700, color: scheme.primary)),
        );
      case ParagraphBlock p:
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text.rich(_spans(p.runs),
              textAlign: switch (p.align) {
                ParaAlign.center => TextAlign.center,
                ParaAlign.right => TextAlign.right,
                ParaAlign.justify => TextAlign.justify,
                ParaAlign.left => TextAlign.left,
              }),
        );
      case ListItemBlock l:
        return Padding(
          padding: EdgeInsets.only(left: 8.0 + 18 * l.level, bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 18, child: Text(l.ordered ? '–' : '•', style: TextStyle(color: scheme.primary))),
            Expanded(child: Text.rich(_spans(l.runs))),
          ]),
        );
      case TableBlock t:
        return _TablePreview(table: t);
      case PageBreakBlock():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(color: scheme.outlineVariant),
        );
    }
  }

  TextSpan _spans(List<TextRun> runs) => TextSpan(children: [
        for (final r in runs)
          TextSpan(
            text: r.text,
            style: TextStyle(
              fontWeight: r.bold ? FontWeight.w700 : null,
              fontStyle: r.italic ? FontStyle.italic : null,
              decoration: r.underline ? TextDecoration.underline : null,
            ),
          ),
      ]);
}

class _TablePreview extends StatelessWidget {
  const _TablePreview({required this.table});
  final TableBlock table;

  static const _maxRows = 40;
  static const _maxCols = 12;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = table.paddedRows;
    final shown = rows.take(_maxRows).toList();
    final cols = table.columnCount.clamp(0, _maxCols);
    if (cols == 0) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(color: scheme.outlineVariant, width: 0.8, borderRadius: BorderRadius.circular(6)),
            children: [
              for (var r = 0; r < shown.length; r++)
                TableRow(
                  decoration: table.headerRow && r == 0 ? BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.5)) : null,
                  children: [
                    for (var c = 0; c < cols; c++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: Text(
                            shown[r][c].text,
                            textAlign: shown[r][c].number != null ? TextAlign.right : TextAlign.left,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: (table.headerRow && r == 0) || shown[r][c].bold ? FontWeight.w700 : null),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        if (rows.length > _maxRows)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(S.of(context).moreRows(rows.length - _maxRows),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.outline)),
          ),
      ]),
    );
  }
}

String describeSize(int bytes) => formatBytes(bytes);
