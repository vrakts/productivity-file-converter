import 'dart:typed_data';

import '../doc_model.dart';
import '../transforms.dart';
import '../util.dart';
import 'docx_writer.dart' show ooxmlCore;

const _ns =
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';

/// Slide size: 16:9 widescreen in EMU.
const _cx = 12192000;
const _cy = 6858000;

/// Writes Microsoft PowerPoint (.pptx) files.
class PptxWriter {
  Uint8List write(DocModel model) {
    final slides = toSlides(model);
    final zip = ZipBuilder();

    final overrides = StringBuffer();
    final presRels = StringBuffer(
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>'
        '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/presProps" Target="presProps.xml"/>'
        '<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/tableStyles" Target="tableStyles.xml"/>');
    final sldIds = StringBuffer();
    for (var i = 0; i < slides.length; i++) {
      final n = i + 1;
      zip.addString('ppt/slides/slide$n.xml', _slide(slides[i]));
      zip.addString('ppt/slides/_rels/slide$n.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/></Relationships>');
      presRels.write(
          '<Relationship Id="rId${n + 10}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide$n.xml"/>');
      sldIds.write('<p:sldId id="${255 + n}" r:id="rId${n + 10}"/>');
      overrides.write(
          '<Override PartName="/ppt/slides/slide$n.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>');
    }

    zip
      ..addString('[Content_Types].xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/><Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/><Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/><Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/><Override PartName="/ppt/presProps.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presProps+xml"/><Override PartName="/ppt/tableStyles.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.tableStyles+xml"/>$overrides<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>')
      ..addString('_rels/.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>')
      ..addString('docProps/core.xml', ooxmlCore(model.title))
      ..addString('ppt/presentation.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<p:presentation $_ns saveSubsetFonts="1"><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst>$sldIds</p:sldIdLst><p:sldSz cx="$_cx" cy="$_cy"/><p:notesSz cx="6858000" cy="9144000"/><p:defaultTextStyle><a:defPPr><a:defRPr lang="en-US"/></a:defPPr></p:defaultTextStyle></p:presentation>')
      ..addString('ppt/_rels/presentation.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$presRels</Relationships>')
      ..addString('ppt/presProps.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<p:presentationPr $_ns/>')
      ..addString('ppt/tableStyles.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<a:tblStyleLst xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" def="{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}"/>')
      ..addString('ppt/slideMasters/slideMaster1.xml', _master)
      ..addString('ppt/slideMasters/_rels/slideMaster1.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/></Relationships>')
      ..addString('ppt/slideLayouts/slideLayout1.xml', _layout)
      ..addString('ppt/slideLayouts/_rels/slideLayout1.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/></Relationships>')
      ..addString('ppt/theme/theme1.xml', officeTheme);
    return zip.build();
  }

  String _slide(SlideData s) {
    final sb = StringBuffer(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<p:sld $_ns><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>');
    final table = s.table;
    final text = s.blocks.where((b) => b is! TableBlock).toList();
    final titleOnly = text.isEmpty && table == null;

    // Title.
    final titleY = titleOnly ? 2286000 : 365125;
    final titleH = titleOnly ? 1500000 : 1100000;
    sb.write('<p:sp><p:nvSpPr><p:cNvPr id="2" name="Title 1"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="838200" y="$titleY"/><a:ext cx="10515600" cy="$titleH"/></a:xfrm></p:spPr><p:txBody><a:bodyPr><a:normAutofit/></a:bodyPr><a:lstStyle/><a:p>');
    if (titleOnly) sb.write('<a:pPr algn="ctr"/>');
    if (s.title.isNotEmpty) sb.write('<a:r><a:rPr lang="en-US" dirty="0"${titleOnly ? ' sz="4400"' : ''}/><a:t>${xmlEsc(s.title)}</a:t></a:r>');
    sb.write('</a:p></p:txBody></p:sp>');

    var top = 1600000;
    final bottom = 6400000;
    if (text.isNotEmpty) {
      final h = table == null ? bottom - top : 1500000;
      sb.write('<p:sp><p:nvSpPr><p:cNvPr id="3" name="Content 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph idx="1"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="838200" y="$top"/><a:ext cx="10515600" cy="$h"/></a:xfrm></p:spPr><p:txBody><a:bodyPr><a:normAutofit/></a:bodyPr><a:lstStyle/>');
      for (final b in text) {
        sb.write(_paragraph(b));
      }
      sb.write('</p:txBody></p:sp>');
      top += h + 150000;
    }
    if (table != null) {
      sb.write(_table(table, 4, top, bottom - top));
    }
    sb.write('</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>');
    return sb.toString();
  }

  String _paragraph(DocBlock b) {
    final (runs, lvl, bullet, ordered, align) = switch (b) {
      ListItemBlock l => (l.runs, l.level.clamp(0, 8), true, l.ordered, ParaAlign.left),
      ParagraphBlock p => (p.runs, 0, false, false, p.align),
      HeadingBlock h => (h.runs.map((r) => r.copyWith(bold: true)).toList(), 0, false, false, ParaAlign.left),
      _ => (const <TextRun>[], 0, false, false, ParaAlign.left),
    };
    final sb = StringBuffer('<a:p><a:pPr');
    if (lvl > 0) sb.write(' lvl="$lvl"');
    if (!bullet) sb.write(' marL="0" indent="0"');
    if (bullet && ordered) sb.write(' marL="${457200 + 457200 * lvl}" indent="-457200"');
    if (align == ParaAlign.center) sb.write(' algn="ctr"');
    if (align == ParaAlign.right) sb.write(' algn="r"');
    sb.write('>');
    if (!bullet) {
      sb.write('<a:buNone/>');
    } else if (ordered) {
      sb.write('<a:buFont typeface="+mj-lt"/><a:buAutoNum type="arabicPeriod"/>');
    }
    sb.write('</a:pPr>');
    for (final r in runs) {
      for (final (i, part) in r.text.split('\n').indexed) {
        if (i > 0) sb.write('<a:br><a:rPr lang="en-US"/></a:br>');
        if (part.isEmpty) continue;
        sb.write('<a:r>${_rPr(r)}<a:t>${xmlEsc(part.replaceAll('\t', '    '))}</a:t></a:r>');
      }
    }
    sb.write('<a:endParaRPr lang="en-US" dirty="0"/></a:p>');
    return sb.toString();
  }

  String _rPr(TextRun r, {int? size, String? color}) {
    final sb = StringBuffer('<a:rPr lang="en-US"');
    if (size != null) sb.write(' sz="$size"');
    if (r.bold) sb.write(' b="1"');
    if (r.italic) sb.write(' i="1"');
    if (r.underline) sb.write(' u="sng"');
    sb.write(' dirty="0"');
    if (color != null) {
      sb.write('><a:solidFill><a:srgbClr val="$color"/></a:solidFill></a:rPr>');
    } else {
      sb.write('/>');
    }
    return sb.toString();
  }

  String _table(TableBlock t, int id, int y, int maxH) {
    final rows = t.paddedRows;
    final cols = t.columnCount;
    if (cols == 0 || rows.isEmpty) return '';
    const width = 10515600;
    final colW = width ~/ cols;
    final rowH = (maxH ~/ rows.length).clamp(250000, 500000);
    final fontSize = rows.length > 9 || cols > 6 ? 1100 : 1400;
    final sb = StringBuffer(
        '<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="$id" name="Table ${id - 1}"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x="838200" y="$y"/><a:ext cx="${colW * cols}" cy="${rowH * rows.length}"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr firstRow="${t.headerRow ? 1 : 0}" bandRow="1"/><a:tblGrid>');
    for (var c = 0; c < cols; c++) {
      sb.write('<a:gridCol w="$colW"/>');
    }
    sb.write('</a:tblGrid>');
    for (var r = 0; r < rows.length; r++) {
      final header = t.headerRow && r == 0;
      sb.write('<a:tr h="$rowH">');
      for (final cell in rows[r]) {
        sb.write('<a:tc><a:txBody><a:bodyPr/><a:lstStyle/>');
        for (final line in cell.text.split('\n')) {
          sb.write('<a:p>');
          if (cell.number != null) sb.write('<a:pPr algn="r"/>');
          if (line.isNotEmpty) {
            sb.write('<a:r>${_rPr(TextRun(line, bold: header || cell.bold), size: fontSize, color: header ? 'FFFFFF' : null)}<a:t>${xmlEsc(line)}</a:t></a:r>');
          }
          sb.write('<a:endParaRPr lang="en-US" sz="$fontSize" dirty="0"/></a:p>');
        }
        final fill = header ? '2F5496' : (r.isEven ? 'E9EDF6' : 'FFFFFF');
        sb.write('</a:txBody><a:tcPr marL="72000" marR="72000" marT="36000" marB="36000">'
            '<a:lnL w="6350"><a:solidFill><a:srgbClr val="BFBFBF"/></a:solidFill></a:lnL>'
            '<a:lnR w="6350"><a:solidFill><a:srgbClr val="BFBFBF"/></a:solidFill></a:lnR>'
            '<a:lnT w="6350"><a:solidFill><a:srgbClr val="BFBFBF"/></a:solidFill></a:lnT>'
            '<a:lnB w="6350"><a:solidFill><a:srgbClr val="BFBFBF"/></a:solidFill></a:lnB>'
            '<a:solidFill><a:srgbClr val="$fill"/></a:solidFill></a:tcPr></a:tc>');
      }
      sb.write('</a:tr>');
    }
    sb.write('</a:tbl></a:graphicData></a:graphic></p:graphicFrame>');
    return sb.toString();
  }
}

String _lvlStyles(List<int> sizes, {required bool bullets}) {
  final sb = StringBuffer();
  for (var l = 0; l < 9; l++) {
    final marL = 228600 + 457200 * l;
    final size = sizes[l < sizes.length ? l : sizes.length - 1];
    sb.write('<a:lvl${l + 1}pPr marL="${bullets ? marL : 0}" indent="${bullets ? -228600 : 0}" algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:lnSpc><a:spcPct val="90000"/></a:lnSpc><a:spcBef><a:spcPts val="${bullets ? 1000 : 0}"/></a:spcBef>');
    if (bullets) {
      sb.write('<a:buFont typeface="Arial" panose="020B0604020202020204" pitchFamily="34" charset="0"/><a:buChar char="${l.isEven ? '•' : '–'}"/>');
    } else {
      sb.write('<a:buNone/>');
    }
    sb.write('<a:defRPr sz="$size" kern="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl${l + 1}pPr>');
  }
  return sb.toString();
}

final _master = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sldMaster $_ns><p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr><p:sp><p:nvSpPr><p:cNvPr id="2" name="Title Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="838200" y="365125"/><a:ext cx="10515600" cy="1325563"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr vert="horz" lIns="91440" tIns="45720" rIns="91440" bIns="45720" rtlCol="0" anchor="ctr"><a:normAutofit/></a:bodyPr><a:lstStyle/><a:p><a:r><a:rPr lang="en-US"/><a:t>Title</a:t></a:r></a:p></p:txBody></p:sp><p:sp><p:nvSpPr><p:cNvPr id="3" name="Text Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="838200" y="1825625"/><a:ext cx="10515600" cy="4351338"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr vert="horz" lIns="91440" tIns="45720" rIns="91440" bIns="45720" rtlCol="0"><a:normAutofit/></a:bodyPr><a:lstStyle/><a:p><a:pPr lvl="0"/><a:r><a:rPr lang="en-US"/><a:t>Text</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld><p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle><a:lvl1pPr algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:lnSpc><a:spcPct val="90000"/></a:lnSpc><a:spcBef><a:spcPct val="0"/></a:spcBef><a:buNone/><a:defRPr sz="4000" b="1" kern="1200"><a:solidFill><a:schemeClr val="tx2"/></a:solidFill><a:latin typeface="+mj-lt"/><a:ea typeface="+mj-ea"/><a:cs typeface="+mj-cs"/></a:defRPr></a:lvl1pPr></p:titleStyle><p:bodyStyle>${_lvlStyles(const [2400, 2000, 1800, 1600], bullets: true)}</p:bodyStyle><p:otherStyle><a:defPPr><a:defRPr lang="en-US"/></a:defPPr>${_lvlStyles(const [1800], bullets: false)}</p:otherStyle></p:txStyles></p:sldMaster>''';

const _layout = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sldLayout $_ns type="obj" preserve="1"><p:cSld name="Title and Content"><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr><p:sp><p:nvSpPr><p:cNvPr id="2" name="Title 1"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-US"/><a:t>Title</a:t></a:r></a:p></p:txBody></p:sp><p:sp><p:nvSpPr><p:cNvPr id="3" name="Content Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph idx="1"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:pPr lvl="0"/><a:r><a:rPr lang="en-US"/><a:t>Text</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>''';

const officeTheme = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office Theme"><a:themeElements><a:clrScheme name="Office"><a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="1F3864"/></a:dk2><a:lt2><a:srgbClr val="E7E6E6"/></a:lt2><a:accent1><a:srgbClr val="2F5496"/></a:accent1><a:accent2><a:srgbClr val="ED7D31"/></a:accent2><a:accent3><a:srgbClr val="A5A5A5"/></a:accent3><a:accent4><a:srgbClr val="FFC000"/></a:accent4><a:accent5><a:srgbClr val="5B9BD5"/></a:accent5><a:accent6><a:srgbClr val="70AD47"/></a:accent6><a:hlink><a:srgbClr val="0563C1"/></a:hlink><a:folHlink><a:srgbClr val="954F72"/></a:folHlink></a:clrScheme><a:fontScheme name="Office"><a:majorFont><a:latin typeface="Calibri Light"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme><a:fmtScheme name="Office"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"><a:tint val="50000"/></a:schemeClr></a:solidFill><a:solidFill><a:schemeClr val="phClr"><a:shade val="80000"/></a:schemeClr></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w="6350" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/><a:miter lim="800000"/></a:ln><a:ln w="12700" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/><a:miter lim="800000"/></a:ln><a:ln w="19050" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/><a:miter lim="800000"/></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"><a:tint val="95000"/></a:schemeClr></a:solidFill><a:solidFill><a:schemeClr val="phClr"><a:shade val="90000"/></a:schemeClr></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>''';
