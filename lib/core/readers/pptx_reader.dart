import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../doc_model.dart';
import '../util.dart';
import 'ooxml_rels.dart';
import 'pptx_canvas.dart';

/// Reads Microsoft PowerPoint (.pptx) files.
class PptxReader {
  DocModel read(Uint8List bytes, String title) {
    final pkg = ZipPackage(bytes);
    final pres = pkg.xml('ppt/presentation.xml');
    if (pres == null) {
      throw ConversionException('Not a PowerPoint file (ppt/presentation.xml missing).');
    }
    final rels = readRels(pkg, 'ppt/presentation.xml');
    final sections = <DocSection>[];
    final canvas = PptxCanvasBuilder(pkg, pres);
    final ids = pres.rootElement.child('sldIdLst')?.childrenNamed('sldId') ??
        const <XmlElement>[];
    for (final sid in ids) {
      if (sid.getAttribute('show') == '0') continue;
      final path = rels[sid.relId];
      if (path == null) continue;
      final slide = pkg.xml(path);
      if (slide == null) continue;
      final s = _readSlide(pkg, path, slide, sections.length + 1);
      SlideCanvas? look;
      try {
        look = canvas.build(path, sections.length + 1);
      } on Object {
        look = null; // PDF output falls back to the text layout.
      }
      sections.add(DocSection(s.kind, s.blocks, name: s.name, notes: s.notes, canvas: look));
    }
    return DocModel(title: title, sections: sections);
  }

  DocSection _readSlide(ZipPackage pkg, String path, XmlDocument slide, int no) {
    var title = '';
    final blocks = <DocBlock>[];
    final tree = slide.rootElement.child('cSld')?.child('spTree');
    if (tree != null) {
      _readTree(tree, blocks, (t) {
        if (title.isEmpty) title = t;
      });
    }
    // Notes.
    String? notes;
    final types = readRelTypes(pkg, path);
    final rels = readRels(pkg, path);
    for (final e in types.entries) {
      if (e.value.endsWith('/notesSlide')) {
        final n = pkg.xml(rels[e.key] ?? '');
        if (n != null) notes = _notesText(n);
      }
    }
    return DocSection(SectionKind.slide, blocks,
        name: title.isEmpty ? 'Slide $no' : title, notes: notes);
  }

  void _readTree(XmlElement tree, List<DocBlock> out, void Function(String) onTitle) {
    for (final e in tree.childElements) {
      switch (e.local) {
        case 'sp':
          _readShape(e, out, onTitle);
        case 'grpSp':
          _readTree(e, out, onTitle);
        case 'graphicFrame':
          final tbl = e.descendantsNamed('tbl').firstOrNull;
          if (tbl != null) out.add(readDrawingTable(tbl));
        case 'AlternateContent':
          final choice = e.child('Choice') ?? e.child('Fallback');
          if (choice != null) _readTree(choice, out, onTitle);
      }
    }
  }

  void _readShape(XmlElement sp, List<DocBlock> out, void Function(String) onTitle) {
    final ph = sp.child('nvSpPr')?.child('nvPr')?.child('ph');
    final phType = ph?.attr('type');
    final txBody = sp.child('txBody');
    if (txBody == null) return;
    final paragraphs = txBody.childrenNamed('p').toList();

    if (phType == 'title' || phType == 'ctrTitle') {
      final t = paragraphs.map((p) => runsText(readDrawingRuns(p))).join(' ').trim();
      onTitle(t);
      return;
    }
    if (phType == 'sldNum' || phType == 'dt' || phType == 'ftr') return;
    final isBodyPlaceholder = ph != null && (phType == null || phType == 'body' || phType == 'obj');

    for (final p in paragraphs) {
      final runs = normalizeRuns(readDrawingRuns(p));
      if (runsText(runs).trim().isEmpty) continue;
      final pPr = p.child('pPr');
      final lvl = int.tryParse(pPr?.attr('lvl') ?? '0') ?? 0;
      final hasBullet = pPr?.child('buChar') != null || pPr?.child('buAutoNum') != null;
      final noBullet = pPr?.child('buNone') != null;
      if (phType == 'subTitle') {
        out.add(ParagraphBlock(runs, align: ParaAlign.center));
      } else if ((isBodyPlaceholder && !noBullet) || hasBullet) {
        out.add(ListItemBlock(runs, level: lvl, ordered: pPr?.child('buAutoNum') != null));
      } else {
        out.add(ParagraphBlock(runs));
      }
    }
  }

  String? _notesText(XmlDocument notes) {
    final texts = <String>[];
    for (final sp in notes.rootElement.descendantsNamed('sp')) {
      final ph = sp.child('nvSpPr')?.child('nvPr')?.child('ph');
      if (ph?.attr('type') != 'body') continue;
      for (final p in sp.descendantsNamed('p')) {
        final t = runsText(readDrawingRuns(p)).trim();
        if (t.isNotEmpty) texts.add(t);
      }
    }
    return texts.isEmpty ? null : texts.join('\n');
  }
}

/// Runs of a DrawingML paragraph (a:p).
List<TextRun> readDrawingRuns(XmlElement p) {
  final runs = <TextRun>[];
  for (final c in p.childElements) {
    switch (c.local) {
      case 'r' || 'fld':
        final rPr = c.child('rPr');
        bool on(String? v) => v == '1' || v == 'true';
        runs.add(TextRun(c.child('t')?.innerText ?? '',
            bold: on(rPr?.attr('b')),
            italic: on(rPr?.attr('i')),
            underline: rPr?.attr('u') != null && rPr?.attr('u') != 'none'));
      case 'br':
        runs.add(const TextRun('\n'));
    }
  }
  return runs;
}

/// DrawingML table (a:tbl) to a [TableBlock].
TableBlock readDrawingTable(XmlElement tbl) {
  final rows = <List<Cell>>[];
  for (final tr in tbl.childrenNamed('tr')) {
    final row = <Cell>[];
    for (final tc in tr.childrenNamed('tc')) {
      final paras = tc.descendantsNamed('p').map((p) => readDrawingRuns(p)).toList();
      final text = paras.map(runsText).join('\n');
      final bold = paras.expand((r) => r).where((r) => r.text.trim().isNotEmpty).let(
          (rs) => rs.isNotEmpty && rs.every((r) => r.bold));
      row.add(Cell.auto(text, bold: bold));
    }
    rows.add(row);
  }
  final firstRow = tbl.child('tblPr')?.attr('firstRow') == '1';
  return TableBlock(rows, headerRow: firstRow || (rows.isNotEmpty && rows.first.every((c) => c.bold)));
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
