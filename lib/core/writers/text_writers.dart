import 'dart:convert';
import 'dart:typed_data';

import '../doc_model.dart';
import '../transforms.dart';
import '../util.dart';

Uint8List _utf8(String s, {bool bom = false}) =>
    Uint8List.fromList([if (bom) ...[0xEF, 0xBB, 0xBF], ...utf8.encode(s)]);

// -------------------------------------------------------------------- HTML

class HtmlWriter {
  Uint8List write(DocModel model) {
    final sb = StringBuffer();
    sb.write('''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${htmlEsc(model.title)}</title>
<style>
  body { font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; max-width: 52rem; margin: 2rem auto; padding: 0 1rem; line-height: 1.55; color: #1d2433; }
  h1, h2, h3, h4, h5, h6 { color: #1f3864; line-height: 1.25; }
  table { border-collapse: collapse; margin: 1rem 0; width: auto; max-width: 100%; display: block; overflow-x: auto; }
  th, td { border: 1px solid #c5cbd6; padding: .35rem .6rem; vertical-align: top; white-space: pre-wrap; }
  th { background: #e7ecf5; text-align: left; }
  td.num { text-align: right; font-variant-numeric: tabular-nums; }
  .slide { border: 1px solid #d5dae3; border-radius: 12px; padding: 1.5rem 2rem; margin: 1.5rem 0; box-shadow: 0 1px 3px rgba(0,0,0,.06); }
  .notes { color: #5b6475; font-style: italic; border-top: 1px dashed #d5dae3; padding-top: .5rem; }
  .page-break { break-after: page; border: 0; border-top: 1px dashed #d5dae3; margin: 2rem 0; }
</style>
</head>
<body>
''');
    if (isSlideModel(model)) {
      for (final s in model.sections) {
        sb.write('<section class="slide">\n');
        if (s.name != null) sb.write('<h2>${htmlEsc(s.name!)}</h2>\n');
        _blocks(s.blocks, sb);
        if (s.notes != null) sb.write('<p class="notes">${htmlEsc(s.notes!)}</p>\n');
        sb.write('</section>\n');
      }
    } else if (isSheetModel(model)) {
      for (final s in model.sections) {
        if (model.sections.length > 1 || s.name != null) {
          sb.write('<h2>${htmlEsc(s.name ?? '')}</h2>\n');
        }
        _blocks(s.blocks, sb);
      }
    } else {
      _blocks(flattenToBlocks(model), sb);
    }
    sb.write('</body>\n</html>\n');
    return _utf8(sb.toString());
  }

  void _blocks(List<DocBlock> blocks, StringBuffer sb) {
    var i = 0;
    while (i < blocks.length) {
      final b = blocks[i];
      switch (b) {
        case HeadingBlock h:
          final l = h.level.clamp(1, 6);
          sb.write('<h$l>${_runs(h.runs)}</h$l>\n');
        case ParagraphBlock p:
          final style = switch (p.align) {
            ParaAlign.center => ' style="text-align:center"',
            ParaAlign.right => ' style="text-align:right"',
            ParaAlign.justify => ' style="text-align:justify"',
            ParaAlign.left => '',
          };
          sb.write(p.text.isEmpty ? '<p>&nbsp;</p>\n' : '<p$style>${_runs(p.runs)}</p>\n');
        case ListItemBlock():
          final items = <ListItemBlock>[];
          while (i < blocks.length && blocks[i] is ListItemBlock) {
            items.add(blocks[i] as ListItemBlock);
            i++;
          }
          _list(items, sb);
          continue;
        case TableBlock t:
          _table(t, sb);
        case PageBreakBlock():
          sb.write('<hr class="page-break">\n');
      }
      i++;
    }
  }

  void _list(List<ListItemBlock> items, StringBuffer sb) {
    final tags = <String>[];
    final open = <bool>[];
    for (final item in items) {
      final lvl = item.level.clamp(0, 9);
      final tag = item.ordered ? 'ol' : 'ul';
      while (tags.length - 1 > lvl) {
        if (open.last) sb.write('</li>');
        sb.write('</${tags.removeLast()}>\n');
        open.removeLast();
      }
      if (tags.length - 1 == lvl && tags.last != tag) {
        if (open.last) sb.write('</li>');
        sb.write('</${tags.removeLast()}>\n');
        open.removeLast();
      }
      while (tags.length - 1 < lvl) {
        if (open.isNotEmpty && !open.last) {
          sb.write('<li>');
          open[open.length - 1] = true;
        }
        sb.write('<$tag>\n');
        tags.add(tag);
        open.add(false);
      }
      if (open.last) sb.write('</li>\n');
      sb.write('<li>${_runs(item.runs)}');
      open[open.length - 1] = true;
    }
    while (tags.isNotEmpty) {
      if (open.removeLast()) sb.write('</li>');
      sb.write('</${tags.removeLast()}>\n');
    }
  }

  void _table(TableBlock t, StringBuffer sb) {
    sb.write('<table>\n');
    final rows = t.paddedRows;
    for (var r = 0; r < rows.length; r++) {
      final header = t.headerRow && r == 0;
      sb.write('<tr>');
      for (final c in rows[r]) {
        final tag = header ? 'th' : 'td';
        final cls = c.number != null && !header ? ' class="num"' : '';
        final text = htmlEsc(c.text);
        sb.write('<$tag$cls>${c.bold && !header ? '<strong>$text</strong>' : text}</$tag>');
      }
      sb.write('</tr>\n');
    }
    sb.write('</table>\n');
  }

  String _runs(List<TextRun> runs) {
    final sb = StringBuffer();
    for (final r in runs) {
      var t = htmlEsc(r.text).replaceAll('\n', '<br>');
      if (r.underline) t = '<u>$t</u>';
      if (r.italic) t = '<em>$t</em>';
      if (r.bold) t = '<strong>$t</strong>';
      sb.write(t);
    }
    return sb.toString();
  }
}

// ---------------------------------------------------------------- Markdown

class MarkdownWriter {
  Uint8List write(DocModel model) {
    final sb = StringBuffer();
    final slides = isSlideModel(model);
    for (final (si, s) in model.sections.indexed) {
      if (slides || isSheetModel(model)) {
        if (si > 0 && slides) sb.write('---\n\n');
        if (s.name != null) sb.write('## ${_esc(s.name!)}\n\n');
      }
      var prevList = false;
      for (final b in s.blocks) {
        if (prevList && b is! ListItemBlock) sb.write('\n');
        prevList = b is ListItemBlock;
        switch (b) {
          case HeadingBlock h:
            sb.write('${'#' * h.level.clamp(1, 6)} ${_plain(h.runs)}\n\n');
          case ParagraphBlock p:
            if (p.text.trim().isEmpty) continue;
            sb.write('${_runs(p.runs)}\n\n');
          case ListItemBlock l:
            sb.write('${'  ' * l.level}${l.ordered ? '1.' : '-'} ${_runs(l.runs)}\n');
          case TableBlock t:
            _table(t, sb);
          case PageBreakBlock():
            sb.write('\n***\n\n');
        }
      }
      if (prevList) sb.write('\n');
      if (s.notes != null) sb.write('> ${_esc(s.notes!).replaceAll('\n', '\n> ')}\n\n');
    }
    return _utf8('${sb.toString().replaceAll(RegExp(r'\n{3,}'), '\n\n').trimRight()}\n');
  }

  void _table(TableBlock t, StringBuffer sb) {
    final rows = t.paddedRows;
    if (rows.isEmpty) return;
    String cell(Cell c) => _esc(c.text).replaceAll('|', r'\|').replaceAll('\n', '<br>');
    // Markdown tables always have a header row: use the first row.
    final header = rows.first;
    sb.write('| ${header.map(cell).join(' | ')} |\n');
    sb.write('|${header.map((_) => ' --- ').join('|')}|\n');
    for (final r in rows.skip(1)) {
      sb.write('| ${r.map(cell).join(' | ')} |\n');
    }
    sb.write('\n');
  }

  String _esc(String s) => s.replaceAllMapped(RegExp(r'([\\`*_\[\]])'), (m) => '\\${m[1]}');

  String _plain(List<TextRun> runs) => _esc(runsText(runs)).replaceAll('\n', ' ');

  String _runs(List<TextRun> runs) {
    final sb = StringBuffer();
    for (final r in runs) {
      var t = _esc(r.text).replaceAll('\n', '  \n');
      if (t.trim().isEmpty) {
        sb.write(t);
        continue;
      }
      // Keep surrounding spaces outside the markers.
      final lead = RegExp(r'^\s*').firstMatch(t)!.group(0)!;
      final trail = RegExp(r'\s*$').firstMatch(t)!.group(0)!;
      t = t.trim();
      if (r.italic) t = '*$t*';
      if (r.bold) t = '**$t**';
      sb.write('$lead$t$trail');
    }
    return sb.toString();
  }
}

// -------------------------------------------------------------- Plain text

class TxtWriter {
  Uint8List write(DocModel model) {
    final sb = StringBuffer();
    final slides = isSlideModel(model);
    for (final (si, s) in model.sections.indexed) {
      if (slides || isSheetModel(model)) {
        if (si > 0) sb.write('\n');
        if (s.name != null) {
          sb.write('${s.name}\n${'=' * s.name!.length.clamp(3, 80)}\n\n');
        }
      }
      for (final b in s.blocks) {
        switch (b) {
          case HeadingBlock h:
            sb.write('${h.text}\n');
            if (h.level <= 2) sb.write('${(h.level <= 1 ? '=' : '-') * h.text.length.clamp(3, 80)}\n');
            sb.write('\n');
          case ParagraphBlock p:
            sb.write('${p.text}\n');
          case ListItemBlock l:
            sb.write('${'    ' * l.level}${l.ordered ? '-' : '•'} ${l.text}\n');
          case TableBlock t:
            _table(t, sb);
          case PageBreakBlock():
            sb.write('\f\n');
        }
      }
      if (s.notes != null) sb.write('\nNotes: ${s.notes}\n');
    }
    return _utf8(sb.toString());
  }

  void _table(TableBlock t, StringBuffer sb) {
    final rows = t.paddedRows;
    if (rows.isEmpty) return;
    final widths = List<int>.filled(t.columnCount, 0);
    for (final r in rows) {
      for (var c = 0; c < r.length; c++) {
        final w = r[c].text.replaceAll('\n', ' ').length.clamp(0, 40);
        if (w > widths[c]) widths[c] = w;
      }
    }
    String fmt(Cell c, int w) {
      var t = c.text.replaceAll('\n', ' ');
      if (t.length > w) t = '${t.substring(0, w - 1)}…';
      return c.number != null ? t.padLeft(w) : t.padRight(w);
    }

    final sep = '+${widths.map((w) => '-' * (w + 2)).join('+')}+';
    sb.write('$sep\n');
    for (var r = 0; r < rows.length; r++) {
      sb.write('| ${[for (var c = 0; c < widths.length; c++) fmt(rows[r][c], widths[c])].join(' | ')} |\n');
      if (r == 0 && t.headerRow) sb.write('${sep.replaceAll('-', '=')}\n');
    }
    sb.write('$sep\n\n');
  }
}

// --------------------------------------------------------------------- CSV

class CsvWriter {
  CsvWriter({this.delimiter = ',', this.bom = true});

  final String delimiter;

  /// A UTF-8 BOM makes Excel open non-ASCII text (e.g. Greek) correctly.
  final bool bom;

  /// Writes the first sheet (or table). Use [writeAll] for every sheet.
  Uint8List write(DocModel model) {
    final sheets = toSheets(model);
    return _utf8(sheets.isEmpty ? '' : _sheet(sheets.first), bom: bom);
  }

  List<(String, Uint8List)> writeAll(DocModel model) => [
        for (final s in toSheets(model)) (s.name, _utf8(_sheet(s), bom: bom)),
      ];

  String _sheet(SheetData s) {
    final sb = StringBuffer();
    for (final r in s.rows) {
      sb.write(r.map((c) => _field(c.number != null ? numText(c.number!) : c.text)).join(delimiter));
      sb.write('\r\n');
    }
    return sb.toString();
  }

  String _field(String v) {
    if (v.contains(delimiter) || v.contains('"') || v.contains('\n') || v.contains('\r') ||
        v.startsWith(' ') || v.endsWith(' ')) {
      return '"${v.replaceAll('"', '""')}"';
    }
    return v;
  }
}

// --------------------------------------------------------------------- RTF

class RtfWriter {
  Uint8List write(DocModel model) {
    final sb = StringBuffer(
        r'{\rtf1\ansi\ansicpg1252\deff0\uc1{\fonttbl{\f0\fswiss\fcharset0 Calibri;}}'
        r'{\colortbl;\red31\green56\blue100;\red47\green84\blue150;}'
        r'{\info{\title ' '${_esc(model.title)}' r'}}'
        '\\paperw11906\\paperh16838\\margl1440\\margr1440\\margt1440\\margb1440\\fs22\n');
    for (final b in flattenToBlocks(model)) {
      switch (b) {
        case HeadingBlock h:
          final size = switch (h.level) { 0 => 52, 1 => 36, 2 => 30, 3 => 26, _ => 24 };
          final lvl = h.level == 0 ? '' : '\\outlinelevel${h.level.clamp(1, 9) - 1}';
          sb.write('\\pard\\plain$lvl\\sb240\\sa120\\keepn\\b\\fs$size\\cf${h.level <= 1 ? 1 : 2} ${_runs(h.runs)}\\par\n');
        case ParagraphBlock p:
          final q = switch (p.align) {
            ParaAlign.center => '\\qc',
            ParaAlign.right => '\\qr',
            ParaAlign.justify => '\\qj',
            ParaAlign.left => '\\ql',
          };
          sb.write('\\pard\\plain$q\\sa120\\fs22 ${_runs(p.runs)}\\par\n');
        case ListItemBlock l:
          final indent = 360 + 360 * l.level;
          sb.write('\\pard\\plain\\fi-360\\li${indent + 360}\\sa60\\fs22 ${l.ordered ? '-' : '\\bullet'}\\tab ${_runs(l.runs)}\\par\n');
        case TableBlock t:
          _table(t, sb);
        case PageBreakBlock():
          sb.write('\\page\n');
      }
    }
    sb.write('}');
    return Uint8List.fromList(latin1.encode(sb.toString()));
  }

  void _table(TableBlock t, StringBuffer sb) {
    final rows = t.paddedRows;
    final cols = t.columnCount;
    if (cols == 0) return;
    final w = 9000 ~/ cols;
    for (var r = 0; r < rows.length; r++) {
      final header = t.headerRow && r == 0;
      sb.write('\\trowd\\trgaph108\\trleft0');
      if (header) sb.write('\\trhdr');
      for (var c = 0; c < cols; c++) {
        sb.write('\\clbrdrt\\brdrs\\brdrw10\\clbrdrl\\brdrs\\brdrw10\\clbrdrb\\brdrs\\brdrw10\\clbrdrr\\brdrs\\brdrw10\\cellx${w * (c + 1)}');
      }
      sb.write('\n');
      for (final cell in rows[r]) {
        final bold = header || cell.bold ? '\\b' : '';
        sb.write('\\pard\\plain\\intbl\\fs20$bold ${_esc(cell.text).replaceAll('\n', '\\line ')}\\cell\n');
      }
      sb.write('\\row\n');
    }
    sb.write('\\pard\\par\n');
  }

  String _runs(List<TextRun> runs) {
    final sb = StringBuffer();
    for (final r in runs) {
      final on = '${r.bold ? '\\b' : ''}${r.italic ? '\\i' : ''}${r.underline ? '\\ul' : ''}';
      final t = _esc(r.text).replaceAll('\n', '\\line ').replaceAll('\t', '\\tab ');
      sb.write(on.isEmpty ? t : '{$on $t}');
    }
    return sb.toString();
  }

  String _esc(String s) {
    final sb = StringBuffer();
    for (final rune in s.runes) {
      if (rune == 0x5C || rune == 0x7B || rune == 0x7D) {
        sb.write('\\${String.fromCharCode(rune)}');
      } else if (rune < 0x80) {
        sb.writeCharCode(rune);
      } else if (rune <= 0xFFFF) {
        sb.write('\\u${rune > 32767 ? rune - 65536 : rune}?');
      } else {
        // Surrogate pair.
        final v = rune - 0x10000;
        final hi = 0xD800 + (v >> 10), lo = 0xDC00 + (v & 0x3FF);
        sb.write('\\u${hi - 65536}?\\u${lo - 65536}?');
      }
    }
    return sb.toString();
  }
}
