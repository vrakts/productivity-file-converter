import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../doc_model.dart';
import '../util.dart';

class _TextStyle {
  bool? bold;
  bool? italic;
  bool? underline;
  bool pageBreakBefore = false;
  bool pageBreakAfter = false;
  String? parent;
  ParaAlign? align;
}

/// Reads OpenDocument text (.odt), spreadsheet (.ods) and presentation
/// (.odp) files.
class OdfReader {
  DocModel read(Uint8List bytes, String title) {
    final pkg = ZipPackage(bytes);
    final content = pkg.xml('content.xml');
    if (content == null) {
      throw ConversionException('Not an OpenDocument file (content.xml missing).');
    }
    _styles.clear();
    _orderedListStyles.clear();
    final stylesDoc = pkg.xml('styles.xml');
    if (stylesDoc != null) _readStyles(stylesDoc.rootElement);
    _readStyles(content.rootElement);

    final metaTitle = pkg
        .xml('meta.xml')
        ?.rootElement
        .descendantsNamed('title')
        .firstOrNull
        ?.innerText
        .trim();
    final docTitle = (metaTitle == null || metaTitle.isEmpty) ? title : metaTitle;

    final body = content.rootElement.child('body');
    final spreadsheet = body?.child('spreadsheet');
    final presentation = body?.child('presentation');
    final text = body?.child('text');
    if (spreadsheet != null) {
      return DocModel(title: docTitle, sections: _readSpreadsheet(spreadsheet));
    }
    if (presentation != null) {
      return DocModel(title: docTitle, sections: _readPresentation(presentation));
    }
    final blocks = <DocBlock>[];
    if (text != null) _readTextContainer(text, blocks, 0);
    return DocModel(title: docTitle, sections: [DocSection(SectionKind.page, blocks)]);
  }

  // ---------------------------------------------------------------- styles

  final _styles = <String, _TextStyle>{};
  final _orderedListStyles = <String, Map<int, bool>>{};

  void _readStyles(XmlElement root) {
    for (final s in root.descendantElements) {
      if (s.local == 'style') {
        final name = s.attr('name');
        if (name == null) continue;
        final st = _TextStyle()..parent = s.attr('parent-style-name');
        final tp = s.child('text-properties');
        if (tp != null) {
          final w = tp.attr('font-weight');
          if (w != null) st.bold = w == 'bold' || (int.tryParse(w) ?? 400) >= 600;
          final fs = tp.attr('font-style');
          if (fs != null) st.italic = fs == 'italic' || fs == 'oblique';
          final u = tp.attr('text-underline-style');
          if (u != null) st.underline = u != 'none';
        }
        final pp = s.child('paragraph-properties');
        if (pp != null) {
          st.pageBreakBefore = pp.attr('break-before') == 'page';
          st.pageBreakAfter = pp.attr('break-after') == 'page';
          st.align = switch (pp.attr('text-align')) {
            'center' => ParaAlign.center,
            'end' || 'right' => ParaAlign.right,
            'justify' => ParaAlign.justify,
            _ => null,
          };
        }
        _styles[name] = st;
      } else if (s.local == 'list-style') {
        final name = s.attr('name');
        if (name == null) continue;
        _orderedListStyles[name] = {
          for (final l in s.childElements)
            (int.tryParse(l.attr('level') ?? '1') ?? 1) - 1:
                l.local == 'list-level-style-number'
        };
      }
    }
  }

  T? _resolve<T>(String? name, T? Function(_TextStyle) pick) {
    var depth = 0;
    while (name != null && depth++ < 10) {
      final st = _styles[name];
      if (st == null) return null;
      final v = pick(st);
      if (v != null) return v;
      name = st.parent;
    }
    return null;
  }

  TextRun _apply(TextRun base, String? styleName) => base.copyWith(
        bold: _resolve(styleName, (s) => s.bold) ?? base.bold,
        italic: _resolve(styleName, (s) => s.italic) ?? base.italic,
        underline: _resolve(styleName, (s) => s.underline) ?? base.underline,
      );

  // ------------------------------------------------------------------ text

  void _readTextContainer(XmlElement e, List<DocBlock> out, int listDepth,
      {bool? ordered}) {
    for (final c in e.childElements) {
      switch (c.local) {
        case 'h':
          final lvl = int.tryParse(c.attr('outline-level') ?? '1') ?? 1;
          final runs = _paragraphRuns(c);
          if (runsText(runs).trim().isNotEmpty) out.add(HeadingBlock(lvl.clamp(1, 6), runs));
        case 'p':
          final style = c.attr('style-name');
          if (_resolve(style, (s) => s.pageBreakBefore ? true : null) == true &&
              out.isNotEmpty) {
            out.add(const PageBreakBlock());
          }
          final runs = _paragraphRuns(c);
          final parent = _rootStyle(style);
          if (parent == 'Title' && runsText(runs).trim().isNotEmpty) {
            out.add(HeadingBlock(0, runs));
          } else if (parent != null && RegExp(r'^Heading_20_(\d)$').hasMatch(parent) &&
              runsText(runs).trim().isNotEmpty) {
            final l = int.parse(RegExp(r'(\d)$').firstMatch(parent)!.group(1)!);
            out.add(HeadingBlock(l, runs));
          } else {
            out.add(ParagraphBlock(runs,
                align: _resolve(style, (s) => s.align) ?? ParaAlign.left));
          }
          if (_resolve(style, (s) => s.pageBreakAfter ? true : null) == true) {
            out.add(const PageBreakBlock());
          }
        case 'list':
          _readList(c, out, listDepth, ordered);
        case 'table':
          out.add(_readTable(c));
        case 'section' || 'index-body' || 'table-of-content' || 'illustration-index' ||
              'alphabetical-index' || 'bibliography':
          _readTextContainer(c, out, listDepth);
      }
    }
  }

  void _readList(XmlElement list, List<DocBlock> out, int depth, bool? ordered,
      [Map<int, bool>? inherited]) {
    final styleName = list.attr('style-name');
    final orderedMap =
        (styleName == null ? null : _orderedListStyles[styleName]) ?? inherited;
    for (final item in list.childElements
        .where((x) => x.local == 'list-item' || x.local == 'list-header')) {
      final isOrdered = orderedMap?[depth] ?? ordered ?? false;
      for (final ic in item.childElements) {
        if (ic.local == 'p' || ic.local == 'h') {
          final runs = _paragraphRuns(ic);
          if (runsText(runs).trim().isNotEmpty) {
            out.add(ListItemBlock(runs, level: depth, ordered: isOrdered));
          }
        } else if (ic.local == 'list') {
          _readList(ic, out, depth + 1, isOrdered, orderedMap);
        }
      }
    }
  }

  String? _rootStyle(String? name) {
    var depth = 0;
    String? last = name;
    while (name != null && depth++ < 10) {
      if (name == 'Title' || name.startsWith('Heading_20_')) return name;
      last = name;
      name = _styles[name]?.parent;
    }
    return last;
  }

  List<TextRun> _paragraphRuns(XmlElement p) {
    final runs = <TextRun>[];
    _collect(p, _apply(const TextRun(''), p.attr('style-name')), runs);
    return normalizeRuns(runs);
  }

  void _collect(XmlElement e, TextRun style, List<TextRun> out) {
    for (final n in e.children) {
      if (n is XmlText || n is XmlCDATA) {
        out.add(style.copyWith(text: n.value!.replaceAll(RegExp(r'\s+'), ' ')));
      } else if (n is XmlElement) {
        switch (n.local) {
          case 'span':
            _collect(n, _apply(style, n.attr('style-name')), out);
          case 'a' || 'meta' || 'ruby' || 'ruby-base':
            _collect(n, style, out);
          case 's':
            out.add(style.copyWith(text: ' ' * (int.tryParse(n.attr('c') ?? '1') ?? 1)));
          case 'tab':
            out.add(style.copyWith(text: '\t'));
          case 'line-break':
            out.add(style.copyWith(text: '\n'));
          case 'page-number' || 'date' || 'time' || 'title' || 'author-name' ||
                'chapter' || 'sequence' || 'bookmark-ref' || 'reference-ref':
            out.add(style.copyWith(text: n.innerText));
        }
      }
    }
  }

  String _cellText(XmlElement cell) {
    final lines = <String>[];
    for (final p in cell.childElements) {
      if (p.local == 'p' || p.local == 'h') {
        lines.add(runsText(_paragraphRuns(p)));
      } else if (p.local == 'list') {
        for (final x in p.descendantsNamed('p')) {
          lines.add(runsText(_paragraphRuns(x)));
        }
      }
    }
    return lines.join('\n');
  }

  bool _cellBold(XmlElement cell) {
    final ps = cell.childElements.where((p) => p.local == 'p').toList();
    if (ps.isEmpty) return false;
    final runs = ps.expand(_paragraphRuns).where((r) => r.text.trim().isNotEmpty).toList();
    return runs.isNotEmpty && runs.every((r) => r.bold);
  }

  TableBlock _readTable(XmlElement table) {
    final rows = <List<Cell>>[];
    var headerRows = 0;
    void readRows(XmlElement e, {bool header = false}) {
      for (final c in e.childElements) {
        switch (c.local) {
          case 'table-row':
            final repeat = int.tryParse(c.attr('number-rows-repeated') ?? '1') ?? 1;
            final row = _readRow(c);
            final empty = row.every((x) => x.isEmpty);
            final times = empty ? (repeat > 1 ? 1 : repeat) : repeat.clamp(1, 1000);
            for (var i = 0; i < times; i++) {
              rows.add(List.of(row));
              if (header) headerRows++;
            }
          case 'table-header-rows':
            readRows(c, header: true);
          case 'table-rows' || 'table-row-group':
            readRows(c, header: header);
        }
      }
    }

    readRows(table);
    // Trim trailing empty rows.
    while (rows.isNotEmpty && rows.last.every((c) => c.isEmpty)) {
      rows.removeLast();
    }
    return TableBlock(rows,
        headerRow: headerRows > 0 ||
            (rows.length > 1 && rows.first.isNotEmpty && rows.first.every((c) => c.bold || c.isEmpty) &&
                rows.first.any((c) => c.bold)));
  }

  List<Cell> _readRow(XmlElement row) {
    final cells = <Cell>[];
    var pendingEmpty = 0;
    for (final c in row.childElements) {
      if (c.local != 'table-cell' && c.local != 'covered-table-cell') continue;
      final repeat = int.tryParse(c.attr('number-columns-repeated') ?? '1') ?? 1;
      final cell = _readCell(c);
      if (cell.isEmpty) {
        pendingEmpty += repeat;
        continue;
      }
      for (var i = 0; i < pendingEmpty; i++) {
        cells.add(const Cell(''));
      }
      pendingEmpty = 0;
      for (var i = 0; i < repeat.clamp(1, 256); i++) {
        cells.add(cell);
      }
    }
    return cells;
  }

  Cell _readCell(XmlElement c) {
    final type = c.attr('value-type');
    final text = _cellText(c);
    final bold = _cellBold(c) || (_resolve(c.attr('style-name'), (s) => s.bold) ?? false);
    switch (type) {
      case 'float' || 'percentage' || 'currency':
        final n = num.tryParse(c.attr('value') ?? '');
        if (n != null) {
          return Cell(text.isEmpty ? numText(n) : text,
              number: type == 'float' ? n : (num.tryParse(text) ?? (type == 'percentage' ? null : n)),
              bold: bold);
        }
        return Cell(text, bold: bold);
      case 'boolean':
        return Cell(text.isNotEmpty ? text : (c.attr('boolean-value') == 'true' ? 'TRUE' : 'FALSE'),
            bold: bold);
      default:
        return Cell(text, bold: bold);
    }
  }

  // ----------------------------------------------------------- spreadsheet

  List<DocSection> _readSpreadsheet(XmlElement sheet) {
    final out = <DocSection>[];
    for (final t in sheet.childrenNamed('table')) {
      final table = _readTable(t);
      out.add(DocSection(SectionKind.sheet, [table],
          name: t.attr('name') ?? 'Sheet${out.length + 1}'));
    }
    return out;
  }

  // ---------------------------------------------------------- presentation

  List<DocSection> _readPresentation(XmlElement pres) {
    final out = <DocSection>[];
    for (final page in pres.childrenNamed('page')) {
      var title = '';
      final blocks = <DocBlock>[];
      String? notes;
      void walk(XmlElement e) {
        for (final c in e.childElements) {
          switch (c.local) {
            case 'frame' || 'custom-shape' || 'rect' || 'ellipse':
              final cls = c.attr('class');
              if (cls == 'page-number' || cls == 'footer' || cls == 'date-time' || cls == 'header') {
                continue;
              }
              final textBox = c.child('text-box') ?? (c.local != 'frame' ? c : null);
              final table = c.child('table');
              if (table != null) {
                blocks.add(_readTable(table));
              } else if (textBox != null) {
                if (cls == 'title' && title.isEmpty) {
                  title = textBox.descendantsNamed('p').map((p) => runsText(_paragraphRuns(p))).join(' ').trim();
                } else {
                  final inner = <DocBlock>[];
                  _readTextContainer(textBox, inner, 0);
                  if (cls == 'subtitle') {
                    for (final b in inner) {
                      if (b is ParagraphBlock) {
                        blocks.add(ParagraphBlock(b.runs, align: ParaAlign.center));
                      } else {
                        blocks.add(b);
                      }
                    }
                  } else {
                    blocks.addAll(inner.where((b) => !(b is ParagraphBlock && b.text.trim().isEmpty)));
                  }
                }
              }
            case 'g':
              walk(c);
            case 'notes':
              final t = c
                  .descendantsNamed('frame')
                  .where((f) => f.attr('class') == 'notes')
                  .expand((f) => f.descendantsNamed('p'))
                  .map((p) => runsText(_paragraphRuns(p)))
                  .where((s) => s.trim().isNotEmpty)
                  .join('\n');
              if (t.isNotEmpty) notes = t;
          }
        }
      }

      walk(page);
      out.add(DocSection(SectionKind.slide, blocks,
          name: title.isEmpty ? (page.attr('name') ?? 'Slide ${out.length + 1}') : title,
          notes: notes));
    }
    return out;
  }
}
