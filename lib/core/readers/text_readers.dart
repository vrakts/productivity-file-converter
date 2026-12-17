import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../doc_model.dart';
import '../util.dart';
import 'codepages.dart';

// ------------------------------------------------------------------- CSV

/// Parses CSV/TSV text. The delimiter is detected when not given.
List<List<String>> parseCsv(String text, {String? delimiter}) {
  final d = delimiter ?? detectDelimiter(text);
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
    } else if (ch == '"' && field.isEmpty) {
      inQuotes = true;
    } else if (ch == d) {
      row.add(field.toString());
      field.clear();
    } else if (ch == '\n' || ch == '\r') {
      row.add(field.toString());
      field.clear();
      rows.add(row);
      row = <String>[];
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
    } else {
      field.write(ch);
    }
    i++;
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    rows.add(row);
  }
  return rows;
}

String detectDelimiter(String text) {
  final sample = text.split('\n').take(10).join('\n');
  const candidates = [',', ';', '\t', '|'];
  var best = ',';
  var bestCount = 0;
  for (final c in candidates) {
    // Count outside of quotes.
    var count = 0;
    var q = false;
    for (final ch in sample.split('')) {
      if (ch == '"') q = !q;
      if (!q && ch == c) count++;
    }
    if (count > bestCount) {
      best = c;
      bestCount = count;
    }
  }
  return best;
}

class CsvReader {
  DocModel read(Uint8List bytes, String title, {String? delimiter}) {
    final rows = parseCsv(decodeText(bytes), delimiter: delimiter);
    final cells = [
      for (final r in rows) [for (final f in r) Cell.auto(f)]
    ];
    return DocModel(title: title, sections: [
      DocSection(SectionKind.sheet, [TableBlock(cells, headerRow: _looksLikeHeader(cells))],
          name: sanitizeName(title))
    ]);
  }

  bool _looksLikeHeader(List<List<Cell>> rows) =>
      rows.length > 1 &&
      rows.first.isNotEmpty &&
      rows.first.every((c) => c.number == null && c.text.isNotEmpty);

  static String sanitizeName(String s) {
    final n = s.replaceAll(RegExp(r'[\[\]\*\?/\\:]'), ' ').trim();
    if (n.isEmpty) return 'Sheet1';
    return n.length > 31 ? n.substring(0, 31) : n;
  }
}

// ------------------------------------------------------------- Plain text

class TxtReader {
  DocModel read(Uint8List bytes, String title) {
    final text = decodeText(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final blocks = <DocBlock>[];
    for (final line in text.split('\n')) {
      if (line.contains('\f')) {
        final parts = line.split('\f');
        for (var i = 0; i < parts.length; i++) {
          if (i > 0) blocks.add(const PageBreakBlock());
          if (parts[i].isNotEmpty) blocks.add(ParagraphBlock.text(parts[i]));
        }
        continue;
      }
      blocks.add(ParagraphBlock.text(line));
    }
    while (blocks.isNotEmpty && blocks.last is ParagraphBlock &&
        (blocks.last as ParagraphBlock).text.isEmpty) {
      blocks.removeLast();
    }
    return DocModel(title: title, sections: [DocSection(SectionKind.page, blocks)]);
  }
}

// ---------------------------------------------------------------- Markdown

class MarkdownReader {
  DocModel read(Uint8List bytes, String title) {
    final lines = decodeText(bytes).replaceAll('\r\n', '\n').split('\n');
    final blocks = <DocBlock>[];
    final para = <String>[];
    void flush() {
      if (para.isNotEmpty) {
        blocks.add(ParagraphBlock(parseInline(para.join(' '))));
        para.clear();
      }
    }

    var i = 0;
    while (i < lines.length) {
      final raw = lines[i];
      final line = raw.trimRight();
      final trimmed = line.trimLeft();
      final indent = line.length - trimmed.length;

      if (trimmed.isEmpty) {
        flush();
        i++;
        continue;
      }
      // Fenced code.
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        flush();
        final fence = trimmed.substring(0, 3);
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith(fence)) {
          blocks.add(ParagraphBlock.text(lines[i]));
          i++;
        }
        i++;
        continue;
      }
      final h = RegExp(r'^(#{1,6})\s+(.*?)\s*#*$').firstMatch(trimmed);
      if (h != null) {
        flush();
        blocks.add(HeadingBlock(h.group(1)!.length, parseInline(h.group(2)!)));
        i++;
        continue;
      }
      // Setext headings.
      if (i + 1 < lines.length && para.isEmpty) {
        final next = lines[i + 1].trim();
        if (RegExp(r'^=+$').hasMatch(next) || RegExp(r'^-{2,}$').hasMatch(next)) {
          blocks.add(HeadingBlock(next.startsWith('=') ? 1 : 2, parseInline(trimmed)));
          i += 2;
          continue;
        }
      }
      if (RegExp(r'^([-*_])(\s*\1){2,}$').hasMatch(trimmed)) {
        flush();
        if (trimmed.startsWith('*') || trimmed.startsWith('_')) {
          blocks.add(const PageBreakBlock());
        }
        i++;
        continue;
      }
      // Tables.
      if (trimmed.startsWith('|') &&
          i + 1 < lines.length &&
          RegExp(r'^\|?\s*:?-{2,}').hasMatch(lines[i + 1].trim())) {
        flush();
        final rows = <List<Cell>>[_tableRow(trimmed, bold: true)];
        i += 2;
        while (i < lines.length && lines[i].trim().startsWith('|')) {
          rows.add(_tableRow(lines[i].trim()));
          i++;
        }
        blocks.add(TableBlock(rows, headerRow: true));
        continue;
      }
      final ul = RegExp(r'^[-*+]\s+(\[[ xX]\]\s+)?(.*)$').firstMatch(trimmed);
      final ol = RegExp(r'^\d+[.)]\s+(.*)$').firstMatch(trimmed);
      if (ul != null || ol != null) {
        flush();
        final text = ul != null ? '${ul.group(1) != null ? (ul.group(1)!.contains(RegExp('[xX]')) ? '☑ ' : '☐ ') : ''}${ul.group(2)}' : ol!.group(1)!;
        blocks.add(ListItemBlock(parseInline(text), level: indent ~/ 2, ordered: ol != null));
        i++;
        continue;
      }
      if (trimmed.startsWith('>')) {
        flush();
        blocks.add(ParagraphBlock(parseInline(trimmed.replaceFirst(RegExp(r'^>\s?'), ''))
            .map((r) => r.copyWith(italic: true))
            .toList()));
        i++;
        continue;
      }
      if (line.endsWith('  ') || raw.endsWith('\\')) {
        para.add(trimmed.replaceAll(RegExp(r'\\$'), ''));
        flush();
      } else {
        para.add(trimmed);
      }
      i++;
    }
    flush();
    return DocModel(title: title, sections: [DocSection(SectionKind.page, blocks)]);
  }

  List<Cell> _tableRow(String line, {bool bold = false}) {
    var l = line.trim();
    if (l.startsWith('|')) l = l.substring(1);
    if (l.endsWith('|')) l = l.substring(0, l.length - 1);
    return [
      for (final c in l.split(RegExp(r'(?<!\\)\|')))
        Cell.auto(runsText(parseInline(c.trim().replaceAll(r'\|', '|'))), bold: bold)
    ];
  }

  static final _inline = RegExp(
      r'(\*\*\*|___)(.+?)\1|(\*\*|__)(.+?)\3|(\*|_)(.+?)\5|`([^`]+)`|!?\[([^\]]*)\]\([^)]*\)|~~(.+?)~~|\\([\\`*_{}\[\]()#+\-.!|])');

  static List<TextRun> parseInline(String text) {
    final runs = <TextRun>[];
    var pos = 0;
    for (final m in _inline.allMatches(text)) {
      // Do not treat intra-word underscores as emphasis.
      if (m.group(5) == '_' && m.start > 0 && RegExp(r'\w').hasMatch(text[m.start - 1])) {
        continue;
      }
      if (m.start < pos) continue;
      runs.add(TextRun(text.substring(pos, m.start)));
      if (m.group(2) != null) {
        runs.add(TextRun(m.group(2)!, bold: true, italic: true));
      } else if (m.group(4) != null) {
        runs.addAll(parseInline(m.group(4)!).map((r) => r.copyWith(bold: true)));
      } else if (m.group(6) != null) {
        runs.addAll(parseInline(m.group(6)!).map((r) => r.copyWith(italic: true)));
      } else if (m.group(7) != null) {
        runs.add(TextRun(m.group(7)!));
      } else if (m.group(8) != null) {
        runs.addAll(parseInline(m.group(8)!));
      } else if (m.group(9) != null) {
        runs.add(TextRun(m.group(9)!));
      } else if (m.group(10) != null) {
        runs.add(TextRun(m.group(10)!));
      }
      pos = m.end;
    }
    runs.add(TextRun(text.substring(pos)));
    return normalizeRuns(runs);
  }
}

// -------------------------------------------------------------------- HTML

class HtmlReader {
  DocModel read(Uint8List bytes, String title) {
    final doc = html_parser.parse(decodeText(bytes));
    final docTitle = doc.querySelector('title')?.text.trim();
    final blocks = <DocBlock>[];
    final body = doc.body ?? doc.documentElement;
    if (body != null) _Walker(blocks).walk(body);
    return DocModel(
        title: (docTitle == null || docTitle.isEmpty) ? title : docTitle,
        sections: [DocSection(SectionKind.page, blocks)]);
  }
}

class _Walker {
  _Walker(this.out);
  final List<DocBlock> out;
  final _inline = <TextRun>[];
  int _listDepth = -1;
  final _ordered = <bool>[];

  static const _skip = {'script', 'style', 'noscript', 'template', 'head', 'svg', 'iframe', 'button', 'select'};

  void _flush() {
    final runs = normalizeRuns(_inline);
    _inline.clear();
    final text = runsText(runs);
    if (text.trim().isEmpty) return;
    out.add(ParagraphBlock(_trim(runs)));
  }

  List<TextRun> _trim(List<TextRun> runs) {
    if (runs.isEmpty) return runs;
    final r = List.of(runs);
    r[0] = r[0].copyWith(text: r[0].text.trimLeft());
    r[r.length - 1] = r.last.copyWith(text: r.last.text.trimRight());
    return normalizeRuns(r);
  }

  List<TextRun> _collectInline(dom.Element e) {
    final saved = List.of(_inline);
    _inline.clear();
    _inlineWalk(e, const TextRun(''));
    final runs = _trim(normalizeRuns(_inline));
    _inline
      ..clear()
      ..addAll(saved);
    return runs;
  }

  void _inlineWalk(dom.Node n, TextRun style) {
    if (n is dom.Text) {
      _inline.add(style.copyWith(text: n.text.replaceAll(RegExp(r'\s+'), ' ')));
      return;
    }
    if (n is! dom.Element) return;
    final tag = n.localName ?? '';
    if (_skip.contains(tag)) return;
    if (tag == 'br') {
      _inline.add(style.copyWith(text: '\n'));
      return;
    }
    final s = switch (tag) {
      'b' || 'strong' || 'th' => style.copyWith(bold: true),
      'i' || 'em' || 'cite' || 'var' => style.copyWith(italic: true),
      'u' || 'ins' => style.copyWith(underline: true),
      _ => _cssStyle(n, style),
    };
    for (final c in n.nodes) {
      _inlineWalk(c, s);
    }
  }

  TextRun _cssStyle(dom.Element e, TextRun style) {
    final css = (e.attributes['style'] ?? '').toLowerCase();
    if (css.isEmpty) return style;
    return style.copyWith(
      bold: css.contains(RegExp(r'font-weight\s*:\s*(bold|[6-9]00)')) ? true : null,
      italic: css.contains(RegExp(r'font-style\s*:\s*italic')) ? true : null,
      underline: css.contains(RegExp(r'text-decoration[^;]*underline')) ? true : null,
    );
  }

  void walk(dom.Node n) {
    if (n is dom.Text) {
      _inline.add(TextRun(n.text.replaceAll(RegExp(r'\s+'), ' ')));
      return;
    }
    if (n is! dom.Element) {
      return;
    }
    final tag = n.localName ?? '';
    if (_skip.contains(tag)) return;
    final h = RegExp(r'^h([1-6])$').firstMatch(tag);
    if (h != null) {
      _flush();
      final runs = _collectInline(n);
      if (runsText(runs).isNotEmpty) out.add(HeadingBlock(int.parse(h.group(1)!), runs));
      return;
    }
    switch (tag) {
      case 'p' || 'blockquote' || 'figcaption' || 'address' || 'dt' || 'dd' || 'caption':
        _flush();
        final runs = _collectInline(n);
        final align = switch ((n.attributes['align'] ?? _cssAlign(n))?.toLowerCase()) {
          'center' => ParaAlign.center,
          'right' => ParaAlign.right,
          'justify' => ParaAlign.justify,
          _ => ParaAlign.left,
        };
        if (runsText(runs).isNotEmpty) {
          out.add(ParagraphBlock(
              tag == 'blockquote' ? runs.map((r) => r.copyWith(italic: true)).toList() : runs,
              align: align));
        }
      case 'pre':
        _flush();
        for (final line in n.text.split('\n')) {
          out.add(ParagraphBlock.text(line));
        }
      case 'ul' || 'ol' || 'menu':
        _flush();
        _listDepth++;
        _ordered.add(tag == 'ol');
        for (final c in n.nodes) {
          walk(c);
        }
        _ordered.removeLast();
        _listDepth--;
      case 'li':
        _flush();
        // Text of the item without nested lists.
        final runs = <TextRun>[];
        final nested = <dom.Element>[];
        final saved = List.of(_inline);
        _inline.clear();
        for (final c in n.nodes) {
          if (c is dom.Element && (c.localName == 'ul' || c.localName == 'ol')) {
            nested.add(c);
          } else {
            _inlineWalk(c, const TextRun(''));
          }
        }
        runs.addAll(_trim(normalizeRuns(_inline)));
        _inline
          ..clear()
          ..addAll(saved);
        if (runsText(runs).isNotEmpty) {
          out.add(ListItemBlock(runs,
              level: _listDepth < 0 ? 0 : _listDepth,
              ordered: _ordered.isNotEmpty && _ordered.last));
        }
        for (final l in nested) {
          walk(l);
        }
      case 'table':
        _flush();
        out.add(_table(n));
      case 'hr':
        _flush();
        if ((n.attributes['style'] ?? '').contains('page-break')) out.add(const PageBreakBlock());
      case 'br':
        _inline.add(const TextRun('\n'));
      case 'b' || 'strong' || 'i' || 'em' || 'u' || 'span' || 'a' || 'code' || 'small' ||
            'sub' || 'sup' || 'mark' || 'abbr' || 'font' || 'label' || 'time' || 'cite' || 'q' || 's':
        _inlineWalk(n, const TextRun(''));
      default:
        // Block containers: div, section, article, body, main...
        final pageBreak = (n.attributes['style'] ?? '').contains(RegExp('page-break-before\\s*:\\s*always'));
        if (pageBreak) {
          _flush();
          out.add(const PageBreakBlock());
        }
        _flush();
        for (final c in n.nodes) {
          walk(c);
        }
        _flush();
    }
  }

  String? _cssAlign(dom.Element e) =>
      RegExp(r'text-align\s*:\s*(\w+)').firstMatch(e.attributes['style'] ?? '')?.group(1);

  TableBlock _table(dom.Element table) {
    final rows = <List<Cell>>[];
    final rowSpans = <int, int>{};
    var header = false;
    for (final tr in table.querySelectorAll('tr')) {
      // Skip rows of nested tables.
      if (tr.parent?.localName != 'table' &&
          !_closestIs(tr, table)) {
        continue;
      }
      final row = <Cell>[];
      // Columns still covered by a cell with rowspan from a row above.
      void skipSpanned() {
        while ((rowSpans[row.length] ?? 0) > 0) {
          rowSpans[row.length] = rowSpans[row.length]! - 1;
          row.add(const Cell(''));
        }
      }

      for (final cell in tr.children.where((c) => c.localName == 'td' || c.localName == 'th')) {
        skipSpanned();
        final runs = _collectInline(cell);
        final isTh = cell.localName == 'th';
        if (isTh && rows.isEmpty) header = true;
        final colSpan = (int.tryParse(cell.attributes['colspan'] ?? '1') ?? 1).clamp(1, 50);
        final rowSpan = (int.tryParse(cell.attributes['rowspan'] ?? '1') ?? 1).clamp(1, 1000);
        for (var i = 0; i < colSpan; i++) {
          if (rowSpan > 1) rowSpans[row.length] = rowSpan - 1;
          row.add(i == 0
              ? Cell.auto(runsText(runs),
                  bold: isTh || (runs.isNotEmpty && runs.every((r) => r.bold || r.text.trim().isEmpty)))
              : const Cell(''));
        }
      }
      skipSpanned();
      rows.add(row);
    }
    return TableBlock(rows, headerRow: header);
  }

  bool _closestIs(dom.Element e, dom.Element table) {
    var p = e.parent;
    while (p != null) {
      if (p.localName == 'table') return identical(p, table);
      p = p.parent;
    }
    return false;
  }
}

// --------------------------------------------------------------------- RTF

class RtfReader {
  DocModel read(Uint8List bytes, String title) {
    final src = String.fromCharCodes(bytes);
    if (!src.startsWith('{\\rtf')) {
      throw ConversionException('Not an RTF file.');
    }
    return DocModel(title: title, sections: [DocSection(SectionKind.page, _Rtf(src).parse())]);
  }
}

class _RtfState {
  bool bold = false, italic = false, underline = false, skip = false;
  int uc = 1;
  _RtfState copy() => _RtfState()
    ..bold = bold
    ..italic = italic
    ..underline = underline
    ..skip = skip
    ..uc = uc;
}

class _Rtf {
  _Rtf(this.s);
  final String s;
  int i = 0;
  int codePage = 1252;
  final _blocks = <DocBlock>[];
  final _runs = <TextRun>[];
  final _stack = <_RtfState>[];
  var _st = _RtfState();

  // Paragraph properties.
  int? _outline;
  int? _listLevel;
  bool _inTable = false;
  ParaAlign _align = ParaAlign.left;
  final _cells = <Cell>[];
  final _rows = <List<Cell>>[];
  final _cellParas = <String>[];
  int _skipChars = 0;

  static const _destinations = {
    'fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'header', 'footer', 'headerl', 'headerr',
    'headerf', 'footerl', 'footerr', 'footerf', 'listtable', 'listoverridetable', 'rsidtbl', 'generator',
    'pntext', 'pntxtb', 'pntxta', 'fldinst', 'themedata', 'colorschememapping', 'latentstyles',
    'datastore', 'xmlnstbl', 'object', 'objdata', 'shppict', 'nonshppict', 'footnote', 'annotation',
    'bkmkstart', 'bkmkend', 'field-inst', 'listtext', 'filetbl', 'revtbl', 'mmathPr', 'wgrffmtfilter',
    'pgdsctbl', 'operator', 'author', 'company', 'title', 'subject', 'keywords', 'comment',
  };

  /// Paragraph style number -> heading level (from the stylesheet).
  final _styleLevels = <int?, int>{};

  void _readStylesheet() {
    final start = s.indexOf(r'{\stylesheet');
    if (start < 0) return;
    var depth = 0;
    var end = start;
    for (; end < s.length; end++) {
      if (s[end] == '{' && (end == 0 || s[end - 1] != '\\')) depth++;
      if (s[end] == '}' && s[end - 1] != '\\') {
        depth--;
        if (depth == 0) break;
      }
    }
    final sheet = s.substring(start + 1, end);
    for (final m in RegExp(r'\{(?:\\\*)?\\s(\d+)([^{}]*(?:\{[^{}]*\}[^{}]*)*)\}').allMatches(sheet)) {
      final body = m.group(2)!;
      final n = int.parse(m.group(1)!);
      final ol = RegExp(r'\\outlinelevel(\d)').firstMatch(body);
      final name = body.split(';').first.replaceAll(RegExp(r'\\[a-z]+-?\d* ?|[{}]'), '').trim().toLowerCase();
      final h = RegExp(r'^(heading|επικεφαλίδα)\s*(\d)$').firstMatch(name);
      if (ol != null) {
        _styleLevels[n] = int.parse(ol.group(1)!);
      } else if (h != null) {
        _styleLevels[n] = int.parse(h.group(2)!) - 1;
      }
    }
  }

  List<DocBlock> parse() {
    _readStylesheet();
    while (i < s.length) {
      final c = s[i];
      if (c == '{') {
        _skipChars = 0;
        _stack.add(_st.copy());
        i++;
        if (s.startsWith('\\*', i)) _st.skip = true;
      } else if (c == '}') {
        _skipChars = 0;
        if (_stack.isNotEmpty) _st = _stack.removeLast();
        i++;
      } else if (c == '\\') {
        _control();
      } else if (c == '\r' || c == '\n') {
        i++;
      } else {
        _text(c);
        i++;
      }
    }
    _endParagraph();
    _endTable();
    return _blocks;
  }

  void _text(String t) {
    if (_st.skip) return;
    if (_skipChars > 0) {
      _skipChars--;
      return;
    }
    _runs.add(TextRun(t, bold: _st.bold, italic: _st.italic, underline: _st.underline));
  }

  void _control() {
    i++; // backslash
    if (i >= s.length) return;
    final c = s[i];
    if (!RegExp('[a-zA-Z]').hasMatch(c)) {
      i++;
      switch (c) {
        case '\'':
          final hex = s.substring(i, (i + 2).clamp(0, s.length));
          i += 2;
          final b = int.tryParse(hex, radix: 16);
          if (b != null) _text(decodeCodePage(b, codePage));
        case '~':
          _text('\u00A0');
        case '-':
          break;
        case '_':
          _text('-');
        case '*':
          _st.skip = true;
        case '\\' || '{' || '}':
          _text(c);
        case '\n' || '\r':
          _endParagraph();
      }
      return;
    }
    final m = RegExp(r'([a-zA-Z]+)(-?\d+)? ?').matchAsPrefix(s, i)!;
    i = m.end;
    final word = m.group(1)!;
    final param = m.group(2) == null ? null : int.parse(m.group(2)!);
    if (_destinations.contains(word)) {
      _st.skip = true;
      return;
    }
    switch (word) {
      case 'ansicpg':
        codePage = param ?? 1252;
      case 'par' || 'sect':
        _endParagraph();
      case 'page':
        _endParagraph();
        _blocks.add(const PageBreakBlock());
      case 'line':
        _text('\n');
      case 'tab':
        _text('\t');
      case 'b':
        _st.bold = param != 0;
      case 'i':
        _st.italic = param != 0;
      case 'ul':
        _st.underline = param != 0;
      case 'ulnone':
        _st.underline = false;
      case 'plain':
        _st
          ..bold = false
          ..italic = false
          ..underline = false;
      case 'pard':
        _outline = null;
        _listLevel = null;
        _inTable = false;
        _align = ParaAlign.left;
      case 'qc':
        _align = ParaAlign.center;
      case 'qr':
        _align = ParaAlign.right;
      case 'qj':
        _align = ParaAlign.justify;
      case 'outlinelevel':
        _outline = param;
      case 'ls':
        _listLevel ??= 0;
      case 'ilvl':
        _listLevel = param ?? 0;
      case 'intbl':
        _inTable = true;
      case 'cell':
        _cellParas.add(runsText(normalizeRuns(_runs)));
        final bold = _runs.where((r) => r.text.trim().isNotEmpty).every((r) => r.bold) &&
            _runs.any((r) => r.text.trim().isNotEmpty);
        _runs.clear();
        _cells.add(Cell.auto(_cellParas.join('\n').trim(), bold: bold));
        _cellParas.clear();
      case 'row':
        _rows.add(List.of(_cells));
        _cells.clear();
      case 'uc':
        _st.uc = param ?? 1;
      case 'u':
        if (_st.skip) return;
        var code = param ?? 0;
        if (code < 0) code += 65536;
        _skipChars = 0;
        _text(String.fromCharCode(code));
        _skipChars = _st.uc;
      case 's':
        final lvl = _styleLevels[param];
        if (lvl != null) _outline = lvl;
      case 'emdash':
        _text('—');
      case 'endash':
        _text('–');
      case 'bullet':
        _text('•');
      case 'lquote':
        _text('‘');
      case 'rquote':
        _text('’');
      case 'ldblquote':
        _text('“');
      case 'rdblquote':
        _text('”');
    }
  }

  void _endParagraph() {
    final runs = normalizeRuns(_runs);
    _runs.clear();
    if (_inTable) {
      _cellParas.add(runsText(runs));
      return;
    }
    _endTable();
    if (_outline != null && runsText(runs).trim().isNotEmpty) {
      _blocks.add(HeadingBlock((_outline! + 1).clamp(1, 6), runs));
    } else if (_listLevel != null && runsText(runs).trim().isNotEmpty) {
      _blocks.add(ListItemBlock(runs, level: _listLevel!));
    } else {
      _blocks.add(ParagraphBlock(runs, align: _align));
    }
  }

  void _endTable() {
    if (_rows.isEmpty) return;
    _blocks.add(TableBlock(List.of(_rows),
        headerRow: _rows.length > 1 && _rows.first.every((c) => c.bold || c.isEmpty)));
    _rows.clear();
  }
}
