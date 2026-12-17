/// Turns plain OCR output into a structured [DocModel]: paragraphs, list
/// items, simple headings and tables (columns separated by wide gaps).
library;

import 'doc_model.dart';

final _bullet = RegExp(r'^\s*([•▪◦●■\-–*»>])\s+(.*)$');
final _numbered = RegExp(r'^\s*(\d{1,3}|[a-zA-Zα-ωΑ-Ω])[.)]\s+(.*)$');

/// A gap of three or more spaces (with `preserve_interword_spaces`) or a
/// tab separates table columns.
final _columnGap = RegExp(r'\s{3,}|\t');

/// Builds a document from the recognised text of one or more pages.
DocModel ocrTextToModel(List<String> pages, String title) {
  final blocks = <DocBlock>[];
  for (var i = 0; i < pages.length; i++) {
    if (i > 0) blocks.add(const PageBreakBlock());
    blocks.addAll(ocrPageToBlocks(pages[i]));
  }
  return withLocaleNumbersIn(DocModel(title: title, sections: [DocSection(SectionKind.page, blocks)]));
}

List<DocBlock> ocrPageToBlocks(String text) {
  final lines = cleanOcrText(text)
      .replaceAll('\r\n', '\n')
      .replaceAll('\f', '\n')
      .split('\n')
      .map((l) => l.replaceAll('\u00A0', ' ').trimRight())
      .toList();

  // Group lines into blank-line separated chunks.
  final chunks = <List<String>>[];
  var cur = <String>[];
  for (final l in lines) {
    if (l.trim().isEmpty) {
      if (cur.isNotEmpty) chunks.add(cur);
      cur = [];
    } else {
      cur.add(l);
    }
  }
  if (cur.isNotEmpty) chunks.add(cur);

  final out = <DocBlock>[];
  for (var c = 0; c < chunks.length; c++) {
    final chunk = chunks[c];
    final para = <String>[];
    final startCount = out.length;

    void flushPara() {
      if (para.isEmpty) return;
      out.add(ParagraphBlock.text(_join(para)));
      para.clear();
    }

    var i = 0;
    while (i < chunk.length) {
      final line = chunk[i];
      // Table: two or more consecutive lines with at least two columns.
      if (_columns(line) >= 2) {
        var j = i;
        while (j < chunk.length && _columns(chunk[j]) >= 2) {
          j++;
        }
        if (j - i >= 2) {
          flushPara();
          final rows = [
            for (final r in chunk.sublist(i, j))
              [for (final cell in r.trim().split(_columnGap)) Cell.auto(cell.trim())]
          ];
          out.add(TableBlock(rows, headerRow: _looksLikeHeader(rows)));
          i = j;
          continue;
        }
      }
      final b = _bullet.firstMatch(line);
      final n = b == null ? _numbered.firstMatch(line) : null;
      if (b != null || n != null) {
        flushPara();
        final indent = line.length - line.trimLeft().length;
        // Continuation lines of the item are indented or start lower case.
        final item = <String>[(b ?? n)!.group(2)!.trim()];
        while (i + 1 < chunk.length &&
            _bullet.firstMatch(chunk[i + 1]) == null &&
            _numbered.firstMatch(chunk[i + 1]) == null &&
            _columns(chunk[i + 1]) < 2 &&
            (chunk[i + 1].length - chunk[i + 1].trimLeft().length > indent ||
                _startsLower(chunk[i + 1]))) {
          i++;
          item.add(chunk[i].trim());
        }
        out.add(ListItemBlock.text(_join(item), level: indent >= 4 ? 1 : 0, ordered: n != null));
        i++;
        continue;
      }
      para.add(line.trim());
      i++;
    }

    // A short single line followed by more text reads as a heading.
    if (para.length == 1 && out.length == startCount && _isHeading(para.first, chunks, c)) {
      out.add(HeadingBlock.text(2, para.first));
      para.clear();
    }
    flushPara();
  }
  return out;
}

bool _isHeading(String line, List<List<String>> chunks, int index) {
  final t = line.trim();
  if (t.length > 70 || t.length < 2) return false;
  if (RegExp(r'[.,;:!?]$').hasMatch(t)) return false;
  if (t.split(RegExp(r'\s+')).length > 10) return false;
  if (index + 1 >= chunks.length) return false;
  final next = chunks[index + 1].join(' ');
  final upper = t == t.toUpperCase() && RegExp(r'\p{L}', unicode: true).hasMatch(t);
  return upper || next.length > t.length * 2;
}

int _columns(String line) => line.trim().split(_columnGap).where((c) => c.trim().isNotEmpty).length;

bool _startsLower(String line) {
  final t = line.trimLeft();
  if (t.isEmpty) return false;
  final ch = t[0];
  return ch != ch.toUpperCase() && ch == ch.toLowerCase();
}

bool _looksLikeHeader(List<List<Cell>> rows) =>
    rows.length > 1 && rows.first.every((c) => c.number == null && c.text.isNotEmpty) &&
    rows.skip(1).any((r) => r.any((c) => c.number != null));

/// Joins wrapped lines, removing hyphenation at line ends.
String _join(List<String> lines) {
  final sb = StringBuffer();
  for (final raw in lines) {
    final l = raw.trim().replaceAll(RegExp(r'\s{2,}'), ' ');
    if (sb.isEmpty) {
      sb.write(l);
      continue;
    }
    final s = sb.toString();
    if (s.endsWith('-') && s.length > 1 && RegExp(r'\p{L}-$', unicode: true).hasMatch(s) && _startsLower(l)) {
      sb.clear();
      sb.write(s.substring(0, s.length - 1));
      sb.write(l);
    } else {
      sb.write(' ');
      sb.write(l);
    }
  }
  return sb.toString();
}

final _greek = RegExp(r'[\u0370-\u03FF\u1F00-\u1FFF]');

/// Fixes frequent recognition slips in Greek text: the micro sign for mu,
/// polytonic capitals for monotonic ones, and bullets read as "+" or "©".
String cleanOcrText(String text) {
  final sb = StringBuffer();
  final chars = text.runes.toList();
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    if (c == 0xB5) {
      final prev = i > 0 ? String.fromCharCode(chars[i - 1]) : '';
      final next = i + 1 < chars.length ? String.fromCharCode(chars[i + 1]) : '';
      sb.write(_greek.hasMatch(prev) || _greek.hasMatch(next) || prev.trim().isEmpty ? 'μ' : 'µ');
      continue;
    }
    sb.write(_monotonic(c));
  }
  return sb
      .toString()
      .split('\n')
      .map((l) => l.replaceFirstMapped(RegExp(r'^(\s*)([+©®°·¢]|\.\.|o(?=\s+\p{Lu}))\s+', unicode: true), (m) => '${m[1]}• '))
      .join('\n');
}

/// Greek Extended letters with breathings only (no other accent) mapped to
/// their plain letters.
String _monotonic(int c) {
  if (c < 0x1F00 || c > 0x1F6F) return String.fromCharCode(c);
  const bases = [
    (0x1F00, 0x1F07, 'α'), (0x1F08, 0x1F0F, 'Α'), (0x1F10, 0x1F15, 'ε'), (0x1F18, 0x1F1D, 'Ε'),
    (0x1F20, 0x1F27, 'η'), (0x1F28, 0x1F2F, 'Η'), (0x1F30, 0x1F37, 'ι'), (0x1F38, 0x1F3F, 'Ι'),
    (0x1F40, 0x1F45, 'ο'), (0x1F48, 0x1F4D, 'Ο'), (0x1F50, 0x1F57, 'υ'), (0x1F59, 0x1F5F, 'Υ'),
    (0x1F60, 0x1F67, 'ω'), (0x1F68, 0x1F6F, 'Ω'),
  ];
  for (final (lo, hi, base) in bases) {
    if (c >= lo && c <= hi) return base;
  }
  return String.fromCharCode(c);
}
