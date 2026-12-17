import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../doc_model.dart';
import '../transforms.dart';

/// TrueType font data for PDF output. Without it the built-in Helvetica is
/// used, which only covers Latin-1 (no Greek or Cyrillic).
class PdfFontData {
  const PdfFontData(
      {required this.regular, required this.bold, required this.italic, required this.boldItalic});
  final ByteData regular;
  final ByteData bold;
  final ByteData italic;
  final ByteData boldItalic;
}

enum PdfPageSize { a4, letter }

const _ink = PdfColor.fromInt(0xFF1D2433);
const _accent = PdfColor.fromInt(0xFF1F3864);
const _accent2 = PdfColor.fromInt(0xFF2F5496);
const _border = PdfColor.fromInt(0xFFC5CBD6);
const _headerFill = PdfColor.fromInt(0xFFE7ECF5);
const _muted = PdfColor.fromInt(0xFF5B6475);

/// Writes PDF files.
class PdfWriter {
  PdfWriter({this.fonts, this.pageSize = PdfPageSize.a4});

  final PdfFontData? fonts;
  final PdfPageSize pageSize;

  Future<Uint8List> write(DocModel model) async {
    final theme = fonts == null
        ? pw.ThemeData.withFont()
        : pw.ThemeData.withFont(
            base: pw.Font.ttf(fonts!.regular),
            bold: pw.Font.ttf(fonts!.bold),
            italic: pw.Font.ttf(fonts!.italic),
            boldItalic: pw.Font.ttf(fonts!.boldItalic),
          );
    final doc = pw.Document(title: model.title, creator: 'File Converter', theme: theme);
    final format = pageSize == PdfPageSize.a4 ? PdfPageFormat.a4 : PdfPageFormat.letter;

    if (isSlideModel(model)) {
      for (final s in toSlides(model)) {
        doc.addPage(_slidePage(s));
      }
    } else if (isSheetModel(model)) {
      for (final s in toSheets(model)) {
        final cols = s.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
        final t = TableBlock(s.rows,
            headerRow: s.rows.length > 1 && s.rows.first.every((c) => c.bold || c.isEmpty));
        doc.addPage(pw.MultiPage(
          pageFormat: cols > 5 ? format.landscape : format,
          margin: const pw.EdgeInsets.all(36),
          maxPages: 5000,
          footer: _footer,
          build: (_) => [
            _heading(HeadingBlock.text(2, s.name)),
            if (s.rows.isNotEmpty) _table(t, compact: cols > 8) else pw.Text(''),
          ],
        ));
      }
    } else {
      final blocks = flattenToBlocks(model);
      doc.addPage(pw.MultiPage(
        pageFormat: format,
        margin: const pw.EdgeInsets.symmetric(horizontal: 56, vertical: 50),
        maxPages: 10000,
        footer: _footer,
        build: (_) => _flow(blocks),
      ));
    }
    if (model.sections.isEmpty) {
      doc.addPage(pw.Page(pageFormat: format, build: (_) => pw.SizedBox()));
    }
    return doc.save();
  }

  pw.Widget _footer(pw.Context ctx) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 12),
        child: pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _muted)),
      );

  List<pw.Widget> _flow(List<DocBlock> blocks) {
    final out = <pw.Widget>[];
    for (final b in blocks) {
      switch (b) {
        case HeadingBlock h:
          out.add(_heading(h));
        case ParagraphBlock p:
          _counters.clear();
          out.add(p.text.isEmpty
              ? pw.SizedBox(height: 8)
              : pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 6),
                  child: pw.RichText(
                    text: _spans(p.runs, const pw.TextStyle(fontSize: 11, color: _ink, lineSpacing: 2)),
                    textAlign: switch (p.align) {
                      ParaAlign.center => pw.TextAlign.center,
                      ParaAlign.right => pw.TextAlign.right,
                      ParaAlign.justify => pw.TextAlign.justify,
                      ParaAlign.left => pw.TextAlign.left,
                    },
                    overflow: pw.TextOverflow.span,
                  )));
        case ListItemBlock l:
          out.add(_listItem(l, 11));
        case TableBlock t:
          _counters.clear();
          if (t.rows.isNotEmpty) {
            out.add(pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 6),
                child: _table(t, compact: t.columnCount > 6)));
          }
        case PageBreakBlock():
          out.add(pw.NewPage());
      }
    }
    return out;
  }

  final _counters = <int, int>{};

  pw.Widget _listItem(ListItemBlock l, double size) {
    String marker;
    if (l.ordered) {
      _counters.removeWhere((k, _) => k > l.level);
      final n = (_counters[l.level] ?? 0) + 1;
      _counters[l.level] = n;
      marker = '$n.';
    } else {
      _counters.removeWhere((k, _) => k >= l.level);
      marker = const ['•', '◦', '▪'][l.level % 3];
    }
    return pw.Padding(
      padding: pw.EdgeInsets.only(left: 14.0 + 16 * l.level, bottom: 3),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.SizedBox(width: 16, child: pw.Text(marker, style: pw.TextStyle(fontSize: size, color: _accent2))),
        pw.Expanded(child: pw.RichText(text: _spans(l.runs, pw.TextStyle(fontSize: size, color: _ink)))),
      ]),
    );
  }

  pw.Widget _heading(HeadingBlock h) {
    _counters.clear();
    final size = switch (h.level) { 0 => 26.0, 1 => 20.0, 2 => 16.0, 3 => 13.5, _ => 12.0 };
    return pw.Header(
      level: h.level.clamp(0, 5),
      decoration: const pw.BoxDecoration(),
      padding: pw.EdgeInsets.zero,
      margin: pw.EdgeInsets.only(top: h.level <= 1 ? 14 : 10, bottom: 6),
      child: pw.RichText(
          text: _spans(h.runs,
              pw.TextStyle(fontSize: size, fontWeight: pw.FontWeight.bold, color: h.level <= 1 ? _accent : _accent2))),
    );
  }

  pw.TextSpan _spans(List<TextRun> runs, pw.TextStyle base) => pw.TextSpan(
        style: base,
        children: [
          for (final r in runs)
            pw.TextSpan(
              text: r.text.replaceAll('\t', '    '),
              style: pw.TextStyle(
                fontWeight: r.bold ? pw.FontWeight.bold : null,
                fontStyle: r.italic ? pw.FontStyle.italic : null,
                decoration: r.underline ? pw.TextDecoration.underline : null,
              ),
            ),
        ],
      );

  pw.Widget _table(TableBlock t, {bool compact = false}) {
    final rows = t.paddedRows;
    final cols = t.columnCount;
    final fontSize = compact ? 7.5 : 9.5;
    // Column widths proportional to content (capped).
    final widths = List<double>.filled(cols, 3);
    for (final r in rows.take(200)) {
      for (var c = 0; c < cols; c++) {
        final len = r[c].text.split('\n').fold<int>(0, (m, l) => l.length > m ? l.length : m).toDouble();
        if (len > widths[c]) widths[c] = len.clamp(3, 40);
      }
    }
    return pw.Table(
      border: pw.TableBorder.all(color: _border, width: 0.5),
      columnWidths: {for (var c = 0; c < cols; c++) c: pw.FlexColumnWidth(widths[c])},
      children: [
        for (var r = 0; r < rows.length; r++)
          pw.TableRow(
            repeat: t.headerRow && r == 0,
            decoration: t.headerRow && r == 0 ? const pw.BoxDecoration(color: _headerFill) : null,
            children: [
              for (final cell in rows[r])
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                  child: pw.Text(cell.text,
                      textAlign: cell.number != null ? pw.TextAlign.right : pw.TextAlign.left,
                      style: pw.TextStyle(
                          fontSize: fontSize,
                          color: _ink,
                          fontWeight: (t.headerRow && r == 0) || cell.bold ? pw.FontWeight.bold : null)),
                ),
            ],
          ),
      ],
    );
  }

  pw.Page _slidePage(SlideData s) {
    final format = PdfPageFormat(28 * PdfPageFormat.cm, 15.75 * PdfPageFormat.cm);
    final text = s.blocks.where((b) => b is! TableBlock).toList();
    final table = s.table;
    final titleOnly = text.isEmpty && table == null;
    return pw.Page(
      pageFormat: format,
      margin: const pw.EdgeInsets.fromLTRB(40, 30, 40, 24),
      build: (ctx) {
        _counters.clear();
        if (titleOnly) {
          return pw.Center(
              child: pw.Text(s.title,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(fontSize: 34, fontWeight: pw.FontWeight.bold, color: _accent)));
        }
        return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(s.title, style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold, color: _accent)),
          pw.Container(height: 2, width: 60, color: _accent2, margin: const pw.EdgeInsets.only(top: 6, bottom: 14)),
          for (final b in text)
            switch (b) {
              ListItemBlock l => _listItem(l, 15),
              ParagraphBlock p => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 6),
                  child: pw.RichText(
                      textAlign: p.align == ParaAlign.center ? pw.TextAlign.center : pw.TextAlign.left,
                      text: _spans(p.runs, const pw.TextStyle(fontSize: 15, color: _ink)))),
              HeadingBlock h => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 6, top: 4),
                  child: pw.RichText(
                      text: _spans(h.runs, pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _accent2)))),
              _ => pw.SizedBox(),
            },
          if (table != null) pw.SizedBox(height: 6),
          if (table != null) _table(table, compact: table.columnCount > 6),
          pw.Spacer(),
          if (s.notes != null)
            pw.Text(s.notes!, style: pw.TextStyle(fontSize: 9, color: _muted, fontStyle: pw.FontStyle.italic)),
        ]);
      },
    );
  }
}
