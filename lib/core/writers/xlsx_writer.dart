import 'dart:typed_data';

import '../doc_model.dart';
import '../transforms.dart';
import '../util.dart';
import 'docx_writer.dart' show ooxmlCore;

/// Writes Microsoft Excel (.xlsx) files.
class XlsxWriter {
  Uint8List write(DocModel model) {
    final sheets = toSheets(model);
    final strings = <String>[];
    final index = <String, int>{};
    int sst(String s) => index.putIfAbsent(s, () {
          strings.add(s);
          return strings.length - 1;
        });

    final zip = ZipBuilder();
    final sheetEntries = StringBuffer();
    final wbRels = StringBuffer();
    final overrides = StringBuffer();
    for (var i = 0; i < sheets.length; i++) {
      final n = i + 1;
      final s = sheets[i];
      zip.addString('xl/worksheets/sheet$n.xml', _sheet(s, sst, header: s.headerRow));
      sheetEntries.write('<sheet name="${xmlEsc(s.name)}" sheetId="$n" r:id="rId$n"/>');
      wbRels.write(
          '<Relationship Id="rId$n" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$n.xml"/>');
      overrides.write(
          '<Override PartName="/xl/worksheets/sheet$n.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    }
    final k = sheets.length;
    wbRels.write(
        '<Relationship Id="rId${k + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '<Relationship Id="rId${k + 2}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>');

    final sstXml = StringBuffer(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="${strings.length}" uniqueCount="${strings.length}">');
    for (final s in strings) {
      sstXml.write('<si><t xml:space="preserve">${xmlEsc(s)}</t></si>');
    }
    sstXml.write('</sst>');

    zip
      ..addString('[Content_Types].xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>$overrides<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>')
      ..addString('_rels/.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>')
      ..addString('docProps/core.xml', ooxmlCore(model.title))
      ..addString('xl/workbook.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><bookViews><workbookView/></bookViews><sheets>$sheetEntries</sheets></workbook>')
      ..addString('xl/_rels/workbook.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$wbRels</Relationships>')
      ..addString('xl/styles.xml', _styles)
      ..addString('xl/sharedStrings.xml', sstXml.toString());
    return zip.build();
  }

  String _sheet(SheetData s, int Function(String) sst, {required int? header}) {
    final cols = s.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m).clamp(0, 16384);
    // Column widths from content length.
    final widths = List<double>.filled(cols, 8);
    for (final r in s.rows.take(500)) {
      for (var c = 0; c < r.length; c++) {
        final len = r[c].text.split('\n').fold<int>(0, (m, l) => l.length > m ? l.length : m);
        final w = (len * 1.1 + 2).clamp(8, 60).toDouble();
        if (w > widths[c]) widths[c] = w;
      }
    }
    final sb = StringBuffer(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">');
    if (header != null) {
      sb.write('<sheetViews><sheetView workbookViewId="0"><pane ySplit="${header + 1}" topLeftCell="A${header + 2}" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>');
    }
    if (cols > 0) {
      sb.write('<cols>');
      for (var c = 0; c < cols; c++) {
        sb.write('<col min="${c + 1}" max="${c + 1}" width="${widths[c].toStringAsFixed(1)}" customWidth="1"/>');
      }
      sb.write('</cols>');
    }
    sb.write('<sheetData>');
    // Excel's sheet limits: 1,048,576 rows and 16,384 columns.
    for (var r = 0; r < s.rows.length && r < 1048576; r++) {
      final row = s.rows[r];
      if (row.every((c) => c.isEmpty)) continue;
      sb.write('<row r="${r + 1}">');
      for (var c = 0; c < row.length && c < 16384; c++) {
        final cell = row[c];
        if (cell.isEmpty) continue;
        final ref = '${columnName(c)}${r + 1}';
        final style = (header == r)
            ? 2
            : cell.bold
                ? 1
                : (cell.text.contains('\n') ? 3 : 0);
        final st = style == 0 ? '' : ' s="$style"';
        if (cell.number != null && cell.number!.isFinite) {
          sb.write('<c r="$ref"$st><v>${cell.number}</v></c>');
        } else {
          // Excel refuses to open a file with a cell over 32,767 characters.
          final text = cell.text.length > _maxCellChars ? '${cell.text.substring(0, _maxCellChars - 1)}…' : cell.text;
          sb.write('<c r="$ref"$st t="s"><v>${sst(text)}</v></c>');
        }
      }
      sb.write('</row>');
    }
    sb.write('</sheetData>');
    if (header != null && cols > 0 && s.rows.length > header + 1) {
      sb.write('<autoFilter ref="A${header + 1}:${columnName(cols - 1)}${_tableEnd(s, header).clamp(1, 1048576)}"/>');
    }
    sb.write('</worksheet>');
    return sb.toString();
  }
}

const _maxCellChars = 32767;

/// Last row (1-based) of the table that starts at [header]: up to the
/// first empty row.
int _tableEnd(SheetData s, int header) {
  var r = header + 1;
  while (r < s.rows.length && s.rows[r].any((c) => !c.isEmpty)) {
    r++;
  }
  return r;
}

const _styles = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="3"><font><sz val="11"/><name val="Calibri"/><family val="2"/></font><font><b/><sz val="11"/><name val="Calibri"/><family val="2"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/><family val="2"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF2F5496"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="0" fontId="2" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment wrapText="1" vertical="top"/></xf></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>''';
