import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../doc_model.dart';
import '../transforms.dart';
import 'slide_pdf.dart';

/// TrueType font data for PDF output. Without it the built-in Helvetica is
/// used, which only covers Latin-1 (no Greek or Cyrillic).
class PdfFontData {
  const PdfFontData(
      {required this.regular, required this.bold, required this.italic, required this.boldItalic, this.families = const {}});
  final ByteData regular;
  final ByteData bold;
  final ByteData italic;
  final ByteData boldItalic;

  /// Fonts standing in for Office fonts in slides, by lower-case Office
  /// name: 'calibri' (Carlito), 'cambria' (Caladea) and 'times new roman'
  /// (Liberation Serif), all with the same widths.
  final Map<String, PdfFontData> families;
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

  PdfPageFormat get _format => pageSize == PdfPageSize.a4 ? PdfPageFormat.a4 : PdfPageFormat.letter;

  Future<Uint8List> write(DocModel model) async {
    final theme = fonts == null
        ? pw.ThemeData.withFont()
        : pw.ThemeData.withFont(
            base: pw.Font.ttf(fonts!.regular),
            bold: pw.Font.ttf(fonts!.bold),
            italic: pw.Font.ttf(fonts!.italic),
            boldItalic: pw.Font.ttf(fonts!.boldItalic),
          );
    if (model.sections.isNotEmpty && model.sections.every((s) => s.canvas != null)) {
      // Presentations whose look is known: drawn as they are. Anything the
      // drawing cannot handle falls back to the slide text layout.
      try {
        final doc = pw.Document(title: model.title, creator: 'File Converter', theme: theme);
        final painter = SlidePdfPainter(fonts: fonts);
        for (final s in model.sections) {
          doc.addPage(painter.page(s.canvas!));
        }
        return await doc.save();
      } on Object {
        model = DocModel(title: model.title, sections: [
          for (final s in model.sections) DocSection(s.kind, s.blocks, name: s.name, notes: s.notes),
        ]);
      }
    }
    final doc = pw.Document(title: model.title, creator: 'File Converter', theme: theme);
    final format = _format;

    if (isSlideModel(model)) {
      for (final s in toSlides(model)) {
        doc.addPage(_slidePage(s));
      }
    } else if (isSheetModel(model)) {
      for (final s in toSheets(model)) {
        final cols = s.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
        final t = TableBlock(s.rows, headerRow: s.headerRow == 0);
        final page = cols > 5 ? format.landscape : format;
        doc.addPage(pw.MultiPage(
          pageFormat: page,
          margin: const pw.EdgeInsets.all(36),
          maxPages: 5000,
          footer: _footer,
          build: (_) => [
            _heading(HeadingBlock.text(2, s.name)),
            if (s.rows.isNotEmpty)
              _table(t, compact: cols > 8, width: page.width - 72, rowMaxHeight: (page.height - 72 - 90) * 0.8)
            else
              pw.Text(''),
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
                child: _table(t,
                    compact: t.columnCount > 6,
                    width: _format.width - 112,
                    rowMaxHeight: (_format.height - 100 - 90) * 0.8)));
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
    // A long item may need several pages: only a paragraph can span pages,
    // so it is drawn as one with the marker in front.
    if (runsText(l.runs).length > 1200) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(left: 14.0 + 16 * l.level, bottom: 3),
        child: pw.RichText(
          overflow: pw.TextOverflow.span,
          text: pw.TextSpan(children: [
            pw.TextSpan(text: '$marker  ', style: pw.TextStyle(fontSize: size, color: _accent2)),
            _spans(l.runs, pw.TextStyle(fontSize: size, color: _ink)),
          ]),
        ),
      );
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

  /// A table row taller than a page makes the PDF layout loop forever, so
  /// each cell keeps only the text that fits in [rowMaxHeight] (with "…").
  pw.Widget _table(TableBlock t, {bool compact = false, required double width, required double rowMaxHeight}) {
    final rows = t.paddedRows;
    final cols = t.columnCount;
    final sample = rows.take(400).toList();
    // Widths from the content: every column gets at least its longest word
    // (so words are not cut, as narrow columns used to do: "C" for "CAT5e"),
    // and the rest of the page goes to the columns with longer text. The
    // font shrinks before words have to be split.
    const pad = 8.0;
    late double fontSize;
    late List<double> widths;
    for (final fs in compact ? const [7.5, 7.0, 6.5, 6.0] : const [9.5, 8.5, 7.5, 7.0, 6.5, 6.0]) {
      final minW = List<double>.filled(cols, 0);
      final prefW = List<double>.filled(cols, 0);
      for (final (ri, r) in sample.indexed) {
        final bold = t.headerRow && ri == 0;
        for (var c = 0; c < cols; c++) {
          for (final line in r[c].text.split('\n')) {
            final lw = _textWidth(line, fs, bold: bold) + pad;
            if (lw > prefW[c]) prefW[c] = lw;
            for (final word in line.split(RegExp(r'\s+'))) {
              final ww = _textWidth(word, fs, bold: bold) + pad + fs * 0.9;
              if (ww > minW[c]) minW[c] = ww;
            }
          }
        }
      }
      for (var c = 0; c < cols; c++) {
        minW[c] = math.min(math.max(minW[c], pad + fs), width * 0.35);
        prefW[c] = math.max(math.min(prefW[c], width * 0.45), minW[c]);
      }
      fontSize = fs;
      final need = minW.fold<double>(0, (a, b) => a + b);
      if (need <= width || fs == 6.0) {
        if (need > width) _capWidest(minW, width);
        widths = _distribute(minW, [for (var c = 0; c < cols; c++) math.max(prefW[c], minW[c])], width);
        break;
      }
    }

    String fit(String text, int c) {
      final colWidth = widths[c] - pad;
      final perLine = math.max(1, (colWidth / (fontSize * 0.55)).floor());
      final maxLines = math.max(1, (rowMaxHeight / (fontSize * 1.4)).floor());
      var used = 0;
      final out = <String>[];
      for (final para in text.split('\n')) {
        final need = math.max(1, (para.length / perLine).ceil());
        if (used + need > maxLines) {
          final room = (maxLines - used) * perLine - 1;
          out.add('${room > 0 ? para.substring(0, math.min(room, para.length)) : ''}…');
          return out.join('\n');
        }
        out.add(para);
        used += need;
      }
      return text;
    }

    return pw.Table(
      border: pw.TableBorder.all(color: _border, width: 0.5),
      columnWidths: {for (var c = 0; c < cols; c++) c: pw.FixedColumnWidth(widths[c])},
      children: [
        for (var r = 0; r < rows.length; r++)
          pw.TableRow(
            repeat: t.headerRow && r == 0,
            decoration: t.headerRow && r == 0 ? const pw.BoxDecoration(color: _headerFill) : null,
            children: [
              for (final (c, cell) in rows[r].indexed)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                  child: pw.Text(fit(cell.text, c),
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

  late final TtfParser? _regularMetrics = fonts == null ? null : TtfParser(fonts!.regular);
  late final TtfParser? _boldMetrics = fonts == null ? null : TtfParser(fonts!.bold);

  /// Width of [text] from the font's glyph advances (an estimate without
  /// embedded fonts).
  double _textWidth(String text, double size, {bool bold = false}) {
    final ttf = bold ? _boldMetrics : _regularMetrics;
    if (ttf != null) {
      var em = 0.0;
      for (final ch in text.runes) {
        final glyph = ttf.charToGlyphIndexMap[ch];
        em += glyph == null ? 0.6 : (ttf.glyphInfoMap[glyph]?.advanceWidth ?? 0.6);
      }
      return em * size;
    }
    var w = 0.0;
    for (final ch in text.runes) {
      final c = String.fromCharCode(ch);
      w += c == ' '
          ? 0.28
          : RegExp(r'[A-ZΑ-ΩMW@%&]').hasMatch(c)
              ? 0.68
              : RegExp(r'[0-9]').hasMatch(c)
                  ? 0.56
                  : RegExp(r'[iljtfr.,:;!|()\[\]\-]').hasMatch(c)
                      ? 0.3
                      : 0.54;
    }
    return w * size * (bold ? 1.08 : 1.0);
  }

  /// Narrows only the widest columns (long URLs, codes) until all fit, so
  /// ordinary words elsewhere keep whole.
  static void _capWidest(List<double> minW, double total) {
    final sorted = [...minW]..sort((a, b) => b.compareTo(a));
    var cap = sorted.first;
    for (var k = 1; k <= sorted.length; k++) {
      final rest = sorted.skip(k).fold<double>(0, (a, b) => a + b);
      final c = (total - rest) / k;
      if (k == sorted.length || c >= sorted[k]) {
        cap = c;
        break;
      }
    }
    for (var i = 0; i < minW.length; i++) {
      if (minW[i] > cap) minW[i] = math.max(cap, 12);
    }
  }

  /// Column widths summing to [total]: at least [minW], extra space shared
  /// by how much more each column would like ([prefW]).
  static List<double> _distribute(List<double> minW, List<double> prefW, double total) {
    final need = minW.fold<double>(0, (a, b) => a + b);
    if (need >= total) return [for (final w in minW) w * total / need];
    var extra = total - need;
    final out = List.of(minW);
    final want = [for (var c = 0; c < minW.length; c++) prefW[c] - minW[c]];
    final wantSum = want.fold<double>(0, (a, b) => a + b);
    if (wantSum > 0) {
      final share = math.min(1.0, extra / wantSum);
      for (var c = 0; c < out.length; c++) {
        out[c] += want[c] * share;
      }
      extra -= wantSum * share;
    }
    if (extra > 0) {
      for (var c = 0; c < out.length; c++) {
        out[c] += extra * out[c] / (total - extra);
      }
    }
    return out;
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
        // Content that does not fit is scaled down: a page silently drops
        // anything that overflows it.
        return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(s.title, style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold, color: _accent)),
          pw.Container(height: 2, width: 60, color: _accent2, margin: const pw.EdgeInsets.only(top: 6, bottom: 14)),
          pw.Expanded(
            child: pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              alignment: pw.Alignment.topLeft,
              child: pw.SizedBox(
                width: format.width - 80,
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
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
                  if (table != null)
                    _table(table,
                        compact: table.columnCount > 6,
                        width: format.width - 80,
                        rowMaxHeight: (format.height - 140) / math.max(1, table.rows.length)),
                ]),
              ),
            ),
          ),
          if (s.notes != null)
            pw.Text(s.notes!, style: pw.TextStyle(fontSize: 9, color: _muted, fontStyle: pw.FontStyle.italic)),
        ]);
      },
    );
  }
}
