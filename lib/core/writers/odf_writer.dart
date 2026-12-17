import 'dart:typed_data';

import '../doc_model.dart';
import '../transforms.dart';
import '../util.dart';

const _nsAll =
    'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" xmlns:number="urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0" xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" xmlns:loext="urn:org:documentfoundation:names:experimental:office:xmlns:loext:1.0"';

enum OdfKind { text, spreadsheet, presentation }

/// Writes OpenDocument files (.odt, .ods, .odp).
class OdfWriter {
  OdfWriter(this.kind);
  final OdfKind kind;

  String get _mime => switch (kind) {
        OdfKind.text => 'application/vnd.oasis.opendocument.text',
        OdfKind.spreadsheet => 'application/vnd.oasis.opendocument.spreadsheet',
        OdfKind.presentation => 'application/vnd.oasis.opendocument.presentation',
      };

  Uint8List write(DocModel model) {
    final (content, styles) = switch (kind) {
      OdfKind.text => (_textContent(model), _textStyles),
      OdfKind.spreadsheet => (_sheetContent(model), _plainStyles),
      OdfKind.presentation => (_presContent(model), _presStyles),
    };
    final zip = ZipBuilder()
      ..addString('mimetype', _mime, stored: true)
      ..addString('META-INF/manifest.xml',
          '<?xml version="1.0" encoding="UTF-8"?>\n<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3"><manifest:file-entry manifest:full-path="/" manifest:version="1.3" manifest:media-type="$_mime"/><manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/><manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/><manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/></manifest:manifest>')
      ..addString('content.xml', content)
      ..addString('styles.xml', styles)
      ..addString('meta.xml',
          '<?xml version="1.0" encoding="UTF-8"?>\n<office:document-meta $_nsAll office:version="1.3"><office:meta><meta:generator>File Converter</meta:generator><dc:title>${xmlEsc(model.title)}</dc:title><meta:creation-date>${DateTime.now().toIso8601String().split('.').first}</meta:creation-date></office:meta></office:document-meta>');
    return zip.build();
  }

  // ------------------------------------------------------------- shared

  static const _textAutoStyles =
      '<style:style style:name="Tb" style:family="text"><style:text-properties fo:font-weight="bold" style:font-weight-asian="bold" style:font-weight-complex="bold"/></style:style>'
      '<style:style style:name="Ti" style:family="text"><style:text-properties fo:font-style="italic" style:font-style-asian="italic" style:font-style-complex="italic"/></style:style>'
      '<style:style style:name="Tu" style:family="text"><style:text-properties style:text-underline-style="solid" style:text-underline-width="auto" style:text-underline-color="font-color"/></style:style>'
      '<style:style style:name="Tbi" style:family="text"><style:text-properties fo:font-weight="bold" fo:font-style="italic"/></style:style>'
      '<style:style style:name="Tbu" style:family="text"><style:text-properties fo:font-weight="bold" style:text-underline-style="solid" style:text-underline-width="auto" style:text-underline-color="font-color"/></style:style>'
      '<style:style style:name="Tiu" style:family="text"><style:text-properties fo:font-style="italic" style:text-underline-style="solid" style:text-underline-width="auto" style:text-underline-color="font-color"/></style:style>'
      '<style:style style:name="Tbiu" style:family="text"><style:text-properties fo:font-weight="bold" fo:font-style="italic" style:text-underline-style="solid" style:text-underline-width="auto" style:text-underline-color="font-color"/></style:style>';

  String _runs(List<TextRun> runs) {
    final sb = StringBuffer();
    for (final r in runs) {
      final t = _textContentEsc(r.text);
      if (t.isEmpty) continue;
      final key = '${r.bold ? 'b' : ''}${r.italic ? 'i' : ''}${r.underline ? 'u' : ''}';
      if (key.isEmpty) {
        sb.write(t);
      } else {
        sb.write('<text:span text:style-name="T$key">$t</text:span>');
      }
    }
    return sb.toString();
  }

  /// Escapes text and encodes tabs, line breaks and repeated spaces.
  String _textContentEsc(String s) {
    final e = xmlEsc(s);
    return e
        .replaceAll('\t', '<text:tab/>')
        .replaceAll('\n', '<text:line-break/>')
        .replaceAllMapped(RegExp(r'  +'), (m) => ' <text:s text:c="${m.group(0)!.length - 1}"/>');
  }

  String _table(TableBlock t, String name, {bool spreadsheet = false, bool headerRows = true}) {
    final rows = t.paddedRows;
    final cols = t.columnCount;
    final sb = StringBuffer('<table:table table:name="${xmlEsc(name)}"${spreadsheet ? '' : ' table:style-name="Tbl"'}>');
    sb.write('<table:table-column table:number-columns-repeated="${cols == 0 ? 1 : cols}"${spreadsheet ? ' table:style-name="co1"' : ''}/>');
    for (var r = 0; r < rows.length; r++) {
      final header = t.headerRow && r == 0;
      if (header && !spreadsheet && headerRows) sb.write('<table:table-header-rows>');
      sb.write('<table:table-row>');
      for (final c in rows[r]) {
        final bold = header || c.bold;
        final cellStyle = spreadsheet
            ? (bold ? ' table:style-name="ceH"' : '')
            : (header ? ' table:style-name="TblH"' : ' table:style-name="TblC"');
        if (c.number != null && c.number!.isFinite) {
          sb.write('<table:table-cell$cellStyle office:value-type="float" office:value="${c.number}"><text:p>${xmlEsc(c.text)}</text:p></table:table-cell>');
        } else if (c.text.isEmpty) {
          sb.write('<table:table-cell$cellStyle/>');
        } else {
          sb.write('<table:table-cell$cellStyle office:value-type="string">');
          for (final line in c.text.split('\n')) {
            sb.write(spreadsheet || !bold
                ? '<text:p>${_textContentEsc(line)}</text:p>'
                : '<text:p><text:span text:style-name="Tb">${_textContentEsc(line)}</text:span></text:p>');
          }
          sb.write('</table:table-cell>');
        }
      }
      sb.write('</table:table-row>');
      if (header && !spreadsheet && headerRows) sb.write('</table:table-header-rows>');
    }
    sb.write('</table:table>');
    return sb.toString();
  }

  /// Writes list items as nested text:list elements.
  String _list(List<ListItemBlock> items, {String paraStyle = 'Standard'}) {
    final sb = StringBuffer();
    var depth = -1;
    final open = <bool>[];
    final ordered = items.first.ordered;
    for (final item in items) {
      final lvl = item.level.clamp(0, 9);
      if (lvl > depth) {
        while (depth < lvl) {
          if (depth >= 0 && !open[depth]) {
            sb.write('<text:list-item>');
            open[depth] = true;
          }
          sb.write(depth < 0
              ? '<text:list text:style-name="${ordered ? 'LN' : 'LB'}">'
              : '<text:list>');
          depth++;
          open.add(false);
        }
      } else {
        while (depth > lvl) {
          if (open[depth]) sb.write('</text:list-item>');
          sb.write('</text:list>');
          open.removeLast();
          depth--;
        }
        if (open[depth]) {
          sb.write('</text:list-item>');
          open[depth] = false;
        }
      }
      sb.write('<text:list-item><text:p text:style-name="$paraStyle">${_runs(item.runs)}</text:p>');
      open[depth] = true;
    }
    while (depth >= 0) {
      if (open[depth]) sb.write('</text:list-item>');
      sb.write('</text:list>');
      depth--;
    }
    return sb.toString();
  }

  static const _listStyles =
      '<text:list-style style:name="LB"><text:list-level-style-bullet text:level="1" text:bullet-char="•"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="0.635cm" fo:text-indent="-0.635cm" fo:margin-left="0.635cm"/></style:list-level-properties></text:list-level-style-bullet><text:list-level-style-bullet text:level="2" text:bullet-char="◦"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="1.27cm" fo:text-indent="-0.635cm" fo:margin-left="1.27cm"/></style:list-level-properties></text:list-level-style-bullet><text:list-level-style-bullet text:level="3" text:bullet-char="▪"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="1.905cm" fo:text-indent="-0.635cm" fo:margin-left="1.905cm"/></style:list-level-properties></text:list-level-style-bullet></text:list-style>'
      '<text:list-style style:name="LN"><text:list-level-style-number text:level="1" style:num-suffix="." style:num-format="1"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="0.635cm" fo:text-indent="-0.635cm" fo:margin-left="0.635cm"/></style:list-level-properties></text:list-level-style-number><text:list-level-style-number text:level="2" style:num-suffix="." style:num-format="a"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="1.27cm" fo:text-indent="-0.635cm" fo:margin-left="1.27cm"/></style:list-level-properties></text:list-level-style-number><text:list-level-style-number text:level="3" style:num-suffix="." style:num-format="i"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="1.905cm" fo:text-indent="-0.635cm" fo:margin-left="1.905cm"/></style:list-level-properties></text:list-level-style-number></text:list-style>';

  // ---------------------------------------------------------------- text

  String _textContent(DocModel model) {
    final blocks = flattenToBlocks(model);
    final body = StringBuffer();
    var tableNo = 0;
    var breakNext = false;
    String pStyle(String base) => breakNext ? 'PB_$base' : base;
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      switch (b) {
        case HeadingBlock h:
          if (h.level == 0) {
            body.write('<text:p text:style-name="${pStyle('Title')}">${_runs(h.runs)}</text:p>');
          } else {
            final l = h.level.clamp(1, 6);
            body.write('<text:h text:style-name="${pStyle('Heading_20_$l')}" text:outline-level="$l">${_runs(h.runs)}</text:h>');
          }
        case ParagraphBlock p:
          final base = switch (p.align) {
            ParaAlign.center => 'Pc',
            ParaAlign.right => 'Pr',
            ParaAlign.justify => 'Pj',
            ParaAlign.left => 'Standard',
          };
          body.write('<text:p text:style-name="${pStyle(base)}">${_runs(p.runs)}</text:p>');
        case ListItemBlock():
          final items = <ListItemBlock>[];
          while (i < blocks.length && blocks[i] is ListItemBlock) {
            final li = blocks[i] as ListItemBlock;
            if (items.isNotEmpty && li.level == 0 && li.ordered != items.first.ordered) break;
            items.add(li);
            i++;
          }
          i--;
          if (breakNext) body.write('<text:p text:style-name="PB_Standard"/>');
          body.write(_list(items, paraStyle: 'List_20_Paragraph'));
        case TableBlock t:
          tableNo++;
          if (breakNext) body.write('<text:p text:style-name="PB_Standard"/>');
          body.write(_table(t, 'Table$tableNo'));
        case PageBreakBlock():
          breakNext = true;
          continue;
      }
      breakNext = false;
    }
    if (breakNext) body.write('<text:p text:style-name="PB_Standard"/>');

    final breakStyles = StringBuffer();
    for (final base in ['Standard', 'Title', 'Pc', 'Pr', 'Pj', for (var l = 1; l <= 6; l++) 'Heading_20_$l']) {
      final parent = base.startsWith('P') && base != 'Standard' ? 'Standard' : base;
      final align = switch (base) {
        'Pc' => ' fo:text-align="center"',
        'Pr' => ' fo:text-align="end"',
        'Pj' => ' fo:text-align="justify"',
        _ => '',
      };
      breakStyles.write('<style:style style:name="PB_$base" style:family="paragraph" style:parent-style-name="$parent"><style:paragraph-properties fo:break-before="page"$align/></style:style>');
    }

    return '<?xml version="1.0" encoding="UTF-8"?>\n<office:document-content $_nsAll office:version="1.3"><office:font-face-decls><style:font-face style:name="Liberation Sans" svg:font-family="\'Liberation Sans\'" style:font-family-generic="swiss"/></office:font-face-decls><office:automatic-styles>'
        '$_textAutoStyles'
        '<style:style style:name="Pc" style:family="paragraph" style:parent-style-name="Standard"><style:paragraph-properties fo:text-align="center"/></style:style>'
        '<style:style style:name="Pr" style:family="paragraph" style:parent-style-name="Standard"><style:paragraph-properties fo:text-align="end"/></style:style>'
        '<style:style style:name="Pj" style:family="paragraph" style:parent-style-name="Standard"><style:paragraph-properties fo:text-align="justify"/></style:style>'
        '$breakStyles'
        '<style:style style:name="Tbl" style:family="table"><style:table-properties style:width="17cm" table:align="margins" fo:margin-top="0.1cm" fo:margin-bottom="0.2cm"/></style:style>'
        '<style:style style:name="TblC" style:family="table-cell"><style:table-cell-properties fo:padding="0.08cm" fo:border="0.5pt solid #a6a6a6"/></style:style>'
        '<style:style style:name="TblH" style:family="table-cell"><style:table-cell-properties fo:padding="0.08cm" fo:border="0.5pt solid #a6a6a6" fo:background-color="#e7ecf5"/></style:style>'
        '$_listStyles'
        '</office:automatic-styles><office:body><office:text>$body</office:text></office:body></office:document-content>';
  }

  // --------------------------------------------------------- spreadsheet

  String _sheetContent(DocModel model) {
    final sheets = toSheets(model);
    final body = StringBuffer();
    for (final s in sheets) {
      final h = s.headerRow;
      // The header row is shown bold (ceH style) wherever it is.
      final t = TableBlock([
        for (final (i, r) in s.rows.indexed)
          i == h && i > 0 ? [for (final c in r) Cell(c.text, number: c.number, bold: true)] : r
      ], headerRow: h == 0);
      body.write(_table(t, s.name, spreadsheet: true));
    }
    return '<?xml version="1.0" encoding="UTF-8"?>\n<office:document-content $_nsAll office:version="1.3"><office:automatic-styles>'
        '<style:style style:name="co1" style:family="table-column"><style:table-column-properties fo:break-before="auto" style:column-width="3.5cm"/></style:style>'
        '<style:style style:name="ceH" style:family="table-cell" style:parent-style-name="Default"><style:table-cell-properties fo:background-color="#dde4f0"/><style:text-properties fo:font-weight="bold" style:font-weight-asian="bold" style:font-weight-complex="bold"/></style:style>'
        '</office:automatic-styles><office:body><office:spreadsheet>$body</office:spreadsheet></office:body></office:document-content>';
  }

  // -------------------------------------------------------- presentation

  String _presContent(DocModel model) {
    final slides = toSlides(model);
    final body = StringBuffer();
    for (var i = 0; i < slides.length; i++) {
      final s = slides[i];
      final text = s.blocks.where((b) => b is! TableBlock).toList();
      final table = s.table;
      final titleOnly = text.isEmpty && table == null;
      body.write('<draw:page draw:name="page${i + 1}" draw:style-name="dp1" draw:master-page-name="Default" presentation:presentation-page-layout-name="AL1">');
      body.write('<draw:frame presentation:style-name="${titleOnly ? 'prTc' : 'prT'}" draw:layer="layout" svg:width="25.2cm" svg:height="${titleOnly ? '3.5cm' : '2.6cm'}" svg:x="1.4cm" svg:y="${titleOnly ? '6cm' : '0.6cm'}" presentation:class="title" presentation:user-transformed="true"><draw:text-box><text:p text:style-name="${titleOnly ? 'PTc' : 'PT'}">${xmlEsc(s.title)}</text:p></draw:text-box></draw:frame>');
      var y = 3.6;
      if (text.isNotEmpty) {
        final h = table == null ? 11.6 : 3.6;
        body.write('<draw:frame presentation:style-name="prO" draw:layer="layout" svg:width="25.2cm" svg:height="${h}cm" svg:x="1.4cm" svg:y="${y}cm" presentation:class="outline" presentation:user-transformed="true"><draw:text-box>');
        var k = 0;
        while (k < text.length) {
          final b = text[k];
          if (b is ListItemBlock) {
            final items = <ListItemBlock>[];
            while (k < text.length && text[k] is ListItemBlock) {
              items.add(text[k] as ListItemBlock);
              k++;
            }
            body.write(_list(items, paraStyle: 'Pl'));
            continue;
          }
          final runs = switch (b) {
            HeadingBlock h => h.runs.map((r) => r.copyWith(bold: true)).toList(),
            ParagraphBlock p => p.runs,
            _ => const <TextRun>[],
          };
          final center = b is ParagraphBlock && b.align == ParaAlign.center;
          body.write('<text:p text:style-name="${center ? 'Ppc' : 'Pp'}">${_runs(runs)}</text:p>');
          k++;
        }
        body.write('</draw:text-box></draw:frame>');
        y += h + 0.3;
      }
      if (table != null) {
        final rows = table.rows.length;
        body.write('<draw:frame draw:style-name="gr1" draw:layer="layout" svg:width="25.2cm" svg:height="${(rows * 0.8).toStringAsFixed(1)}cm" svg:x="1.4cm" svg:y="${y}cm">');
        body.write(_table(table, 'Table${i + 1}', headerRows: false));
        body.write('</draw:frame>');
      }
      body.write('</draw:page>');
    }
    return '<?xml version="1.0" encoding="UTF-8"?>\n<office:document-content $_nsAll office:version="1.3"><office:automatic-styles>'
        '<style:style style:name="dp1" style:family="drawing-page"/>'
        '<style:style style:name="gr1" style:family="graphic"><style:graphic-properties draw:stroke="none" draw:fill="none"/></style:style>'
        '<style:style style:name="prT" style:family="presentation"><style:graphic-properties draw:fill="none" draw:stroke="none" draw:textarea-vertical-align="middle" draw:auto-grow-height="false" draw:fit-to-size="false" style:shrink-to-fit="true"/><style:paragraph-properties fo:text-align="start"/><style:text-properties fo:font-size="36pt" fo:font-weight="bold" fo:color="#1f3864"/></style:style>'
        '<style:style style:name="prTc" style:family="presentation"><style:graphic-properties draw:fill="none" draw:stroke="none" draw:textarea-vertical-align="middle" draw:auto-grow-height="false"/><style:paragraph-properties fo:text-align="center"/><style:text-properties fo:font-size="44pt" fo:font-weight="bold" fo:color="#1f3864"/></style:style>'
        '<style:style style:name="prO" style:family="presentation"><style:graphic-properties draw:fill="none" draw:stroke="none" draw:auto-grow-height="false" draw:fit-to-size="false" style:shrink-to-fit="true"/><style:text-properties fo:font-size="22pt"/></style:style>'
        '<style:style style:name="PT" style:family="paragraph"><style:paragraph-properties fo:text-align="start"/><style:text-properties fo:font-size="34pt" fo:font-weight="bold" fo:color="#1f3864"/></style:style>'
        '<style:style style:name="PTc" style:family="paragraph"><style:paragraph-properties fo:text-align="center"/><style:text-properties fo:font-size="44pt" fo:font-weight="bold" fo:color="#1f3864"/></style:style>'
        '<style:style style:name="Pp" style:family="paragraph"><style:paragraph-properties fo:margin-left="0cm" fo:margin-top="0.2cm" fo:text-indent="0cm"/><style:text-properties fo:font-size="20pt"/></style:style>'
        '<style:style style:name="Ppc" style:family="paragraph"><style:paragraph-properties fo:margin-top="0.2cm" fo:text-align="center"/><style:text-properties fo:font-size="20pt"/></style:style>'
        '<style:style style:name="Pl" style:family="paragraph"><style:paragraph-properties fo:margin-top="0.15cm"/><style:text-properties fo:font-size="20pt"/></style:style>'
        '<style:style style:name="Tbl" style:family="table"/>'
        '<style:style style:name="TblC" style:family="table-cell"><style:graphic-properties draw:fill="solid" draw:fill-color="#e9edf6"/><style:paragraph-properties fo:border="0.5pt solid #bfbfbf"/><style:text-properties fo:font-size="14pt"/></style:style>'
        '<style:style style:name="TblH" style:family="table-cell"><style:graphic-properties draw:fill="solid" draw:fill-color="#c9d4ea"/><style:paragraph-properties fo:border="0.5pt solid #bfbfbf"/><style:text-properties fo:font-size="14pt" fo:font-weight="bold"/></style:style>'
        '$_textAutoStyles$_listStyles'
        '</office:automatic-styles><office:body><office:presentation>$body</office:presentation></office:body></office:document-content>';
  }
}

const _plainStyles =
    '<?xml version="1.0" encoding="UTF-8"?>\n<office:document-styles $_nsAll office:version="1.3"><office:styles><style:style style:name="Default" style:family="table-cell"/></office:styles></office:document-styles>';

String _h(int l, String size) =>
    '<style:style style:name="Heading_20_$l" style:display-name="Heading $l" style:family="paragraph" style:parent-style-name="Heading" style:next-style-name="Standard" style:default-outline-level="$l" style:class="text"><style:paragraph-properties fo:margin-top="${l == 1 ? '0.42' : '0.3'}cm" fo:margin-bottom="0.15cm" fo:keep-with-next="always"/><style:text-properties fo:font-size="$size" fo:font-weight="bold" fo:color="${l <= 1 ? '#1f3864' : '#2f5496'}"/></style:style>';

final _textStyles =
    '<?xml version="1.0" encoding="UTF-8"?>\n<office:document-styles $_nsAll office:version="1.3"><office:font-face-decls><style:font-face style:name="Liberation Sans" svg:font-family="\'Liberation Sans\'" style:font-family-generic="swiss"/></office:font-face-decls><office:styles>'
    '<style:default-style style:family="paragraph"><style:paragraph-properties fo:margin-bottom="0.21cm" fo:line-height="115%"/><style:text-properties style:font-name="Liberation Sans" fo:font-size="11pt"/></style:default-style>'
    '<style:style style:name="Standard" style:family="paragraph" style:class="text"/>'
    '<style:style style:name="Heading" style:family="paragraph" style:parent-style-name="Standard" style:next-style-name="Standard" style:class="text"/>'
    '<style:style style:name="Title" style:family="paragraph" style:parent-style-name="Heading" style:class="chapter"><style:paragraph-properties fo:margin-bottom="0.4cm"/><style:text-properties fo:font-size="26pt" fo:color="#1f3864"/></style:style>'
    '${_h(1, '18pt')}${_h(2, '15pt')}${_h(3, '13pt')}${_h(4, '12pt')}${_h(5, '11pt')}${_h(6, '11pt')}'
    '<style:style style:name="List_20_Paragraph" style:display-name="List Paragraph" style:family="paragraph" style:parent-style-name="Standard"><style:paragraph-properties fo:margin-bottom="0.07cm"/></style:style>'
    '</office:styles><office:automatic-styles><style:page-layout style:name="pm1"><style:page-layout-properties fo:page-width="21cm" fo:page-height="29.7cm" style:print-orientation="portrait" fo:margin-top="2cm" fo:margin-bottom="2cm" fo:margin-left="2cm" fo:margin-right="2cm"/></style:page-layout></office:automatic-styles>'
    '<office:master-styles><style:master-page style:name="Standard" style:page-layout-name="pm1"/></office:master-styles></office:document-styles>';

const _presStyles =
    '<?xml version="1.0" encoding="UTF-8"?>\n<office:document-styles $_nsAll office:version="1.3"><office:styles><style:default-style style:family="graphic"><style:text-properties style:font-name="Liberation Sans" fo:font-size="18pt"/></style:default-style></office:styles>'
    '<office:automatic-styles><style:page-layout style:name="PM1"><style:page-layout-properties fo:margin-top="0cm" fo:margin-bottom="0cm" fo:margin-left="0cm" fo:margin-right="0cm" fo:page-width="28cm" fo:page-height="15.75cm" style:print-orientation="landscape"/></style:page-layout>'
    '<style:style style:name="Mdp1" style:family="drawing-page"><style:drawing-page-properties draw:background-size="full" draw:fill="solid" draw:fill-color="#ffffff"/></style:style></office:automatic-styles>'
    '<office:master-styles><style:master-page style:name="Default" style:page-layout-name="PM1" draw:style-name="Mdp1"/></office:master-styles></office:document-styles>';
