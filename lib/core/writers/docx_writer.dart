import 'dart:typed_data';

import '../doc_model.dart';
import '../transforms.dart';
import '../util.dart';

/// Writes Microsoft Word (.docx) files.
class DocxWriter {
  Uint8List write(DocModel model) {
    final blocks = flattenToBlocks(model);
    final body = StringBuffer();
    var orderedNums = 0;
    var currentOrdered = 0;
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      final prev = i > 0 ? blocks[i - 1] : null;
      if (b is ListItemBlock && b.ordered &&
          !(prev is ListItemBlock && (prev.ordered || prev.level > 0))) {
        orderedNums++;
        currentOrdered = 2 + orderedNums;
      }
      switch (b) {
        case HeadingBlock h:
          body.write(_p(h.runs, style: h.level == 0 ? 'Title' : 'Heading${h.level.clamp(1, 6)}'));
        case ParagraphBlock p:
          body.write(_p(p.runs, align: p.align));
        case ListItemBlock l:
          body.write(_p(l.runs,
              numId: l.ordered ? (currentOrdered == 0 ? 2 : currentOrdered) : 1,
              level: l.level.clamp(0, 8)));
        case TableBlock t:
          body.write(_table(t));
          // Word requires a paragraph between adjacent tables and at the end.
          body.write('<w:p/>');
        case PageBreakBlock():
          body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }
    }

    final document = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr></w:body></w:document>''';

    final zip = ZipBuilder()
      ..addString('[Content_Types].xml', _contentTypes)
      ..addString('_rels/.rels', _rootRels)
      ..addString('docProps/core.xml', _core(model.title))
      ..addString('docProps/app.xml', _app)
      ..addString('word/document.xml', document)
      ..addString('word/_rels/document.xml.rels', _docRels)
      ..addString('word/styles.xml', _styles)
      ..addString('word/numbering.xml', _numbering(orderedNums))
      ..addString('word/settings.xml', _settings);
    return zip.build();
  }

  String _p(List<TextRun> runs,
      {String? style, ParaAlign align = ParaAlign.left, int? numId, int level = 0}) {
    final ppr = StringBuffer();
    if (style != null) ppr.write('<w:pStyle w:val="$style"/>');
    if (numId != null) {
      ppr.write('<w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="$level"/><w:numId w:val="$numId"/></w:numPr>');
    }
    if (align != ParaAlign.left) {
      ppr.write('<w:jc w:val="${switch (align) {
        ParaAlign.center => 'center',
        ParaAlign.right => 'right',
        ParaAlign.justify => 'both',
        ParaAlign.left => 'left',
      }}"/>');
    }
    final sb = StringBuffer('<w:p>');
    if (ppr.isNotEmpty) sb.write('<w:pPr>$ppr</w:pPr>');
    for (final r in runs) {
      sb.write(_run(r));
    }
    sb.write('</w:p>');
    return sb.toString();
  }

  String _run(TextRun r) {
    final rpr = StringBuffer();
    if (r.bold) rpr.write('<w:b/>');
    if (r.italic) rpr.write('<w:i/>');
    if (r.underline) rpr.write('<w:u w:val="single"/>');
    final sb = StringBuffer('<w:r>');
    if (rpr.isNotEmpty) sb.write('<w:rPr>$rpr</w:rPr>');
    final parts = r.text.split(RegExp(r'(?=[\n\t])|(?<=[\n\t])'));
    for (final part in parts) {
      if (part == '\n') {
        sb.write('<w:br/>');
      } else if (part == '\t') {
        sb.write('<w:tab/>');
      } else if (part.isNotEmpty) {
        sb.write('<w:t xml:space="preserve">${xmlEsc(part)}</w:t>');
      }
    }
    sb.write('</w:r>');
    return sb.toString();
  }

  String _table(TableBlock t) {
    final rows = t.paddedRows;
    final cols = t.columnCount;
    if (cols == 0) return '';
    final width = (9026 / cols).floor();
    final sb = StringBuffer(
        '<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="0" w:type="auto"/><w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="0" w:lastColumn="0" w:noHBand="0" w:noVBand="1"/></w:tblPr><w:tblGrid>');
    for (var c = 0; c < cols; c++) {
      sb.write('<w:gridCol w:w="$width"/>');
    }
    sb.write('</w:tblGrid>');
    for (var r = 0; r < rows.length; r++) {
      final header = t.headerRow && r == 0;
      sb.write('<w:tr>');
      if (header) sb.write('<w:trPr><w:tblHeader/></w:trPr>');
      for (final cell in rows[r]) {
        sb.write('<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/>');
        if (header) sb.write('<w:shd w:val="clear" w:color="auto" w:fill="E7ECF5"/>');
        sb.write('</w:tcPr>');
        final lines = cell.text.split('\n');
        for (final line in lines) {
          final align = cell.number != null ? ParaAlign.right : ParaAlign.left;
          sb.write(_p([TextRun(line, bold: cell.bold || header)], align: align));
        }
        sb.write('</w:tc>');
      }
      sb.write('</w:tr>');
    }
    sb.write('</w:tbl>');
    return sb.toString();
  }
}

String _core(String title) => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>${xmlEsc(title)}</dc:title><dc:creator>File Converter</dc:creator><dcterms:created xsi:type="dcterms:W3CDTF">${DateTime.now().toUtc().toIso8601String().split('.').first}Z</dcterms:created></cp:coreProperties>''';

String ooxmlCore(String title) => _core(title);

const _app = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>File Converter</Application></Properties>''';

const _contentTypes = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/><Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/></Types>''';

const _rootRels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/></Relationships>''';

const _docRels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/></Relationships>''';

const _settings = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:defaultTabStop w:val="720"/><w:compat><w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat></w:settings>''';

String _heading(int level, int size, String color, {int before = 240}) =>
    '<w:style w:type="paragraph" w:styleId="Heading$level"><w:name w:val="heading $level"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="$before" w:after="80"/><w:outlineLvl w:val="${level - 1}"/></w:pPr><w:rPr><w:b/><w:color w:val="$color"/><w:sz w:val="$size"/></w:rPr></w:style>';

final _styles = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Calibri" w:cs="Calibri"/><w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style><w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:spacing w:after="200"/></w:pPr><w:rPr><w:sz w:val="52"/><w:color w:val="1F3864"/></w:rPr></w:style>${_heading(1, 36, '1F3864', before: 360)}${_heading(2, 30, '2F5496')}${_heading(3, 26, '2F5496')}${_heading(4, 24, '2F5496')}${_heading(5, 22, '2F5496')}${_heading(6, 22, '595959')}<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:spacing w:after="40"/><w:ind w:left="720"/><w:contextualSpacing/></w:pPr></w:style><w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style><w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:space="0" w:color="A6A6A6"/><w:left w:val="single" w:sz="4" w:space="0" w:color="A6A6A6"/><w:bottom w:val="single" w:sz="4" w:space="0" w:color="A6A6A6"/><w:right w:val="single" w:sz="4" w:space="0" w:color="A6A6A6"/><w:insideH w:val="single" w:sz="4" w:space="0" w:color="A6A6A6"/><w:insideV w:val="single" w:sz="4" w:space="0" w:color="A6A6A6"/></w:tblBorders></w:tblPr></w:style></w:styles>''';

String _levels(bool ordered) {
  const bullets = ['•', '◦', '▪'];
  final sb = StringBuffer();
  for (var l = 0; l < 9; l++) {
    final fmt = ordered ? const ['decimal', 'lowerLetter', 'lowerRoman'][l % 3] : 'bullet';
    final text = ordered ? '%${l + 1}.' : bullets[l % 3];
    sb.write('<w:lvl w:ilvl="$l"><w:start w:val="1"/><w:numFmt w:val="$fmt"/><w:lvlText w:val="$text"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="${720 + 360 * l}" w:hanging="360"/></w:pPr></w:lvl>');
  }
  return sb.toString();
}

String _numbering(int extraOrdered) => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>${_levels(false)}</w:abstractNum><w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="hybridMultilevel"/>${_levels(true)}</w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num><w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>${[for (var i = 1; i <= extraOrdered; i++) '<w:num w:numId="${2 + i}"><w:abstractNumId w:val="1"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>'].join()}</w:numbering>''';
