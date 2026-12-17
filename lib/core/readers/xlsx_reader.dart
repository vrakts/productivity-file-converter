import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../doc_model.dart';
import '../util.dart';
import 'ooxml_rels.dart';

/// Reads Microsoft Excel (.xlsx / .xlsm) files.
class XlsxReader {
  DocModel read(Uint8List bytes, String title) {
    final pkg = ZipPackage(bytes);
    final wb = pkg.xml('xl/workbook.xml');
    if (wb == null) {
      throw ConversionException('Not an Excel workbook (xl/workbook.xml missing).');
    }
    final rels = readRels(pkg, 'xl/workbook.xml');
    final shared = _sharedStrings(pkg.xml('xl/sharedStrings.xml'));
    final styles = _Styles(pkg.xml('xl/styles.xml'));

    final sections = <DocSection>[];
    final sheetsEl = wb.rootElement.child('sheets');
    for (final s in sheetsEl?.childrenNamed('sheet') ?? const <XmlElement>[]) {
      final name = s.attr('name') ?? 'Sheet${sections.length + 1}';
      final rid = s.relId;
      final target = rels[rid];
      if (target == null) continue;
      final sheet = pkg.xml(target);
      if (sheet == null) continue; // chart sheets etc.
      final rows = _readSheet(sheet, shared, styles);
      sections.add(DocSection(SectionKind.sheet,
          [TableBlock(rows, headerRow: rows.isNotEmpty && rows.first.any((c) => c.bold))],
          name: name));
    }
    if (sections.isEmpty) {
      sections.add(DocSection(SectionKind.sheet, [TableBlock([])], name: 'Sheet1'));
    }
    return DocModel(title: title, sections: sections);
  }

  List<String> _sharedStrings(XmlDocument? doc) {
    if (doc == null) return const [];
    return [
      for (final si in doc.rootElement.childrenNamed('si')) _richText(si),
    ];
  }

  String _richText(XmlElement si) {
    final sb = StringBuffer();
    for (final c in si.childElements) {
      if (c.local == 't') {
        sb.write(c.innerText);
      } else if (c.local == 'r') {
        for (final t in c.childrenNamed('t')) {
          sb.write(t.innerText);
        }
      }
    }
    return sb.toString();
  }

  List<List<Cell>> _readSheet(XmlDocument sheet, List<String> shared, _Styles styles) {
    final data = sheet.rootElement.child('sheetData');
    if (data == null) return [];
    final rows = <List<Cell>>[];
    var nextRow = 1;
    for (final r in data.childrenNamed('row')) {
      final rn = int.tryParse(r.attr('r') ?? '') ?? nextRow;
      while (nextRow < rn) {
        rows.add([]);
        nextRow++;
      }
      final row = <Cell>[];
      var nextCol = 0;
      for (final c in r.childrenNamed('c')) {
        final ref = c.attr('r');
        final col = ref == null ? nextCol : columnIndex(ref);
        while (row.length < col) {
          row.add(const Cell(''));
        }
        row.add(_cell(c, shared, styles));
        nextCol = col + 1;
      }
      // Trim trailing empty cells.
      while (row.isNotEmpty && row.last.isEmpty) {
        row.removeLast();
      }
      rows.add(row);
      nextRow = rn + 1;
    }
    while (rows.isNotEmpty && rows.last.isEmpty) {
      rows.removeLast();
    }
    return rows;
  }

  Cell _cell(XmlElement c, List<String> shared, _Styles styles) {
    final t = c.attr('t') ?? 'n';
    final v = c.child('v')?.innerText;
    final s = int.tryParse(c.attr('s') ?? '0') ?? 0;
    final bold = styles.isBold(s);
    switch (t) {
      case 's':
        final i = int.tryParse(v ?? '');
        return Cell(i != null && i < shared.length ? shared[i] : '', bold: bold);
      case 'inlineStr':
        final is_ = c.child('is');
        return Cell(is_ == null ? '' : _richText(is_), bold: bold);
      case 'str' || 'e':
        return Cell(v ?? '', bold: bold);
      case 'b':
        return Cell(v == '1' ? 'TRUE' : 'FALSE', bold: bold);
      default:
        if (v == null || v.isEmpty) return Cell('', bold: bold);
        final n = num.tryParse(v);
        if (n == null) return Cell(v, bold: bold);
        if (styles.isDate(s)) return Cell(excelDateToString(n), bold: bold);
        return Cell(numText(n), number: n, bold: bold);
    }
  }
}

String excelDateToString(num serial) {
  final base = DateTime.utc(1899, 12, 30);
  final ms = (serial * 86400000).round();
  final d = base.add(Duration(milliseconds: ms));
  String two(int x) => x.toString().padLeft(2, '0');
  final date = '${d.year}-${two(d.month)}-${two(d.day)}';
  if (serial < 1) return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  if (serial == serial.floor()) return date;
  return '$date ${two(d.hour)}:${two(d.minute)}';
}

class _Styles {
  _Styles(XmlDocument? doc) {
    if (doc == null) return;
    final root = doc.rootElement;
    final custom = <int, String>{};
    for (final f in root.child('numFmts')?.childrenNamed('numFmt') ?? const <XmlElement>[]) {
      final id = int.tryParse(f.attr('numFmtId') ?? '');
      if (id != null) custom[id] = f.attr('formatCode') ?? '';
    }
    final boldFonts = <int>{};
    for (final (i, f) in (root.child('fonts')?.childrenNamed('font') ?? const <XmlElement>[]).indexed) {
      final b = f.child('b');
      if (b != null && b.attr('val') != '0' && b.attr('val') != 'false') boldFonts.add(i);
    }
    for (final (i, xf) in (root.child('cellXfs')?.childrenNamed('xf') ?? const <XmlElement>[]).indexed) {
      final fmt = int.tryParse(xf.attr('numFmtId') ?? '0') ?? 0;
      final font = int.tryParse(xf.attr('fontId') ?? '0') ?? 0;
      if (boldFonts.contains(font)) _bold.add(i);
      if ((fmt >= 14 && fmt <= 22) || (fmt >= 45 && fmt <= 47) ||
          (custom[fmt] != null && _looksLikeDate(custom[fmt]!))) {
        _date.add(i);
      }
    }
  }

  final _bold = <int>{};
  final _date = <int>{};

  bool isBold(int style) => _bold.contains(style);
  bool isDate(int style) => _date.contains(style);

  static bool _looksLikeDate(String code) {
    final stripped = code
        .replaceAll(RegExp(r'"[^"]*"'), '')
        .replaceAll(RegExp(r'\[[^\]]*\]'), '')
        .toLowerCase();
    return RegExp(r'[dmyhs]').hasMatch(stripped) && !stripped.contains('general');
  }
}
