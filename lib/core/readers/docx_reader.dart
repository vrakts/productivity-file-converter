import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../doc_model.dart';
import '../util.dart';

/// Reads Microsoft Word (.docx) files.
class DocxReader {
  DocModel read(Uint8List bytes, String title) {
    final pkg = ZipPackage(bytes);
    final doc = pkg.xml('word/document.xml');
    if (doc == null) {
      throw ConversionException('Not a Word document (word/document.xml missing).');
    }
    _headingStyles = _readHeadingStyles(pkg.xml('word/styles.xml'));
    _orderedLists = _readNumbering(pkg.xml('word/numbering.xml'));

    final body = doc.rootElement.child('body');
    final blocks = <DocBlock>[];
    if (body != null) _readContainer(body, blocks);
    final docTitle = _coreTitle(pkg) ?? title;
    return DocModel(
        title: docTitle, sections: [DocSection(SectionKind.page, blocks)]);
  }

  Map<String, int> _headingStyles = {};

  /// numId -> ilvl -> ordered?
  Map<String, Map<int, bool>> _orderedLists = {};

  void _readContainer(XmlElement container, List<DocBlock> out) {
    for (final e in container.childElements) {
      switch (e.local) {
        case 'p':
          _readParagraph(e, out);
        case 'tbl':
          out.add(_readTable(e));
        case 'sdt':
          final content = e.child('sdtContent');
          if (content != null) _readContainer(content, out);
        case 'customXml' || 'ins' || 'smartTag' || 'moveTo':
          _readContainer(e, out);
      }
    }
  }

  void _readParagraph(XmlElement p, List<DocBlock> out) {
    final pPr = p.child('pPr');
    if (pPr?.child('pageBreakBefore') != null &&
        _isOn(pPr!.child('pageBreakBefore')!)) {
      out.add(const PageBreakBlock());
    }
    var pageBreakAfter = false;
    final runs = <TextRun>[];
    _collectRuns(p, runs, const TextRun(''), () => pageBreakAfter = true);
    final norm = normalizeRuns(runs);

    final styleId = pPr?.child('pStyle')?.attr('val');
    int? heading = styleId == null ? null : _headingStyles[styleId];
    final outline = pPr?.child('outlineLvl')?.attr('val');
    if (heading == null && outline != null) {
      final l = int.tryParse(outline);
      if (l != null && l < 9) heading = l + 1;
    }
    final numPr = pPr?.child('numPr');
    final align = switch (pPr?.child('jc')?.attr('val')) {
      'center' => ParaAlign.center,
      'right' || 'end' => ParaAlign.right,
      'both' || 'distribute' => ParaAlign.justify,
      _ => ParaAlign.left,
    };

    if (norm.isNotEmpty || (heading == null && numPr == null)) {
      if (heading != null && norm.isNotEmpty) {
        out.add(HeadingBlock(heading.clamp(0, 6), norm));
      } else if (numPr != null && norm.isNotEmpty) {
        final numId = numPr.child('numId')?.attr('val') ?? '';
        final lvl = int.tryParse(numPr.child('ilvl')?.attr('val') ?? '0') ?? 0;
        if (numId == '0') {
          out.add(ParagraphBlock(norm, align: align));
        } else {
          out.add(ListItemBlock(norm,
              level: lvl, ordered: _orderedLists[numId]?[lvl] ?? false));
        }
      } else {
        out.add(ParagraphBlock(norm, align: align));
      }
    }
    if (pageBreakAfter) out.add(const PageBreakBlock());

    // Text boxes and shapes anchored in the paragraph. Word stores each
    // twice (modern drawing and a VML fallback): only the first is read,
    // and boxes nested in boxes are read through their parent.
    for (final box in p.descendantsNamed('txbxContent')) {
      var keep = true;
      for (var a = box.parentElement; a != null && a != p; a = a.parentElement) {
        if (a.local == 'Fallback' || a.local == 'txbxContent') {
          keep = false;
          break;
        }
      }
      if (keep) _readContainer(box, out);
    }
  }

  void _collectRuns(XmlElement e, List<TextRun> runs, TextRun style,
      void Function() onPageBreak) {
    for (final c in e.childElements) {
      switch (c.local) {
        case 'r':
          final rPr = c.child('rPr');
          final s = rPr == null
              ? style
              : style.copyWith(
                  bold: _flag(rPr, 'b') ?? style.bold,
                  italic: _flag(rPr, 'i') ?? style.italic,
                  underline: rPr.child('u') != null
                      ? rPr.child('u')!.attr('val') != 'none'
                      : style.underline);
          for (final t in c.childElements) {
            switch (t.local) {
              case 't':
                runs.add(s.copyWith(text: t.innerText));
              case 'tab':
                runs.add(s.copyWith(text: '\t'));
              case 'br':
                if (t.attr('type') == 'page') {
                  onPageBreak();
                } else {
                  runs.add(s.copyWith(text: '\n'));
                }
              case 'cr':
                runs.add(s.copyWith(text: '\n'));
              case 'noBreakHyphen':
                runs.add(s.copyWith(text: '-'));
              case 'sym':
                final code = int.tryParse(t.attr('char') ?? '', radix: 16);
                if (code != null) {
                  runs.add(s.copyWith(text: code >= 0xF000 ? '•' : String.fromCharCode(code)));
                }
            }
          }
        case 'hyperlink' || 'ins' || 'moveTo' || 'smartTag' || 'fldSimple' || 'customXml' ||
              'sdt' || 'sdtContent':
          _collectRuns(c, runs, style, onPageBreak);
      }
    }
  }

  bool? _flag(XmlElement rPr, String name) {
    final e = rPr.child(name);
    if (e == null) return null;
    return _isOn(e);
  }

  bool _isOn(XmlElement e) {
    final v = e.attr('val');
    return v == null || !(v == '0' || v == 'false' || v == 'off');
  }

  TableBlock _readTable(XmlElement tbl) {
    final rows = <List<Cell>>[];
    var header = false;
    for (final (ri, tr) in tbl.childrenNamed('tr').indexed) {
      if (ri == 0 && tr.child('trPr')?.child('tblHeader') != null) header = true;
      final row = <Cell>[];
      for (final tc in tr.childElements.where((e) => e.local == 'tc' || e.local == 'sdt')) {
        final cell = tc.local == 'sdt' ? tc.child('sdtContent')?.child('tc') : tc;
        if (cell == null) continue;
        final inner = <DocBlock>[];
        _readContainer(cell, inner);
        final texts = <String>[];
        var allBold = true;
        var any = false;
        for (final b in inner) {
          final runs = switch (b) {
            HeadingBlock h => h.runs,
            ParagraphBlock p => p.runs,
            ListItemBlock l => l.runs,
            TableBlock t => [
                TextRun(t.rows.map((r) => r.map((c) => c.text).join(' ')).join('\n'))
              ],
            PageBreakBlock() => const <TextRun>[],
          };
          if (b is PageBreakBlock) continue;
          texts.add(runsText(runs));
          for (final r in runs) {
            if (r.text.trim().isEmpty) continue;
            any = true;
            if (!r.bold) allBold = false;
          }
        }
        row.add(Cell.auto(texts.join('\n'), bold: any && allBold));
        final span = int.tryParse(cell.child('tcPr')?.child('gridSpan')?.attr('val') ?? '1') ?? 1;
        for (var i = 1; i < span; i++) {
          row.add(const Cell(''));
        }
      }
      rows.add(row);
    }
    if (!header && rows.length > 1 && rows.first.isNotEmpty &&
        rows.first.every((c) => c.bold || c.isEmpty)) {
      header = true;
    }
    return TableBlock(rows, headerRow: header);
  }

  Map<String, int> _readHeadingStyles(XmlDocument? styles) {
    final map = <String, int>{
      'Title': 0,
      for (var i = 1; i <= 9; i++) 'Heading$i': i,
    };
    if (styles == null) return map;
    for (final s in styles.rootElement.childrenNamed('style')) {
      if (s.attr('type') != 'paragraph') continue;
      final id = s.attr('styleId');
      if (id == null) continue;
      final name = (s.child('name')?.attr('val') ?? '').toLowerCase();
      final m = RegExp(r'^heading\s*(\d)$').firstMatch(name);
      if (m != null) {
        map[id] = int.parse(m.group(1)!);
      } else if (name == 'title') {
        map[id] = 0;
      } else {
        final ol = s.child('pPr')?.child('outlineLvl')?.attr('val');
        final l = ol == null ? null : int.tryParse(ol);
        if (l != null && l < 9) map[id] = l + 1;
      }
    }
    return map;
  }

  Map<String, Map<int, bool>> _readNumbering(XmlDocument? numbering) {
    if (numbering == null) return {};
    final abstract = <String, Map<int, bool>>{};
    for (final a in numbering.rootElement.childrenNamed('abstractNum')) {
      final id = a.attr('abstractNumId');
      if (id == null) continue;
      abstract[id] = {
        for (final lvl in a.childrenNamed('lvl'))
          int.tryParse(lvl.attr('ilvl') ?? '0') ?? 0:
              !const {'bullet', 'none', ''}
                  .contains(lvl.child('numFmt')?.attr('val') ?? 'bullet')
      };
    }
    return {
      for (final n in numbering.rootElement.childrenNamed('num'))
        if (n.attr('numId') != null)
          n.attr('numId')!:
              abstract[n.child('abstractNumId')?.attr('val')] ?? const {}
    };
  }

  String? _coreTitle(ZipPackage pkg) {
    final core = pkg.xml('docProps/core.xml');
    final t = core?.rootElement.child('title')?.innerText.trim();
    return (t == null || t.isEmpty) ? null : t;
  }
}
