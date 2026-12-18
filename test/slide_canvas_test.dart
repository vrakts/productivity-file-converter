// PowerPoint slides drawn as they look: the canvas read from a .pptx
// (pictures, shapes, colours, background, table) and the PDF drawn from it.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_converter/core/doc_model.dart';
import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

PdfFontData fonts() {
  PdfFontData family(String name, [Map<String, PdfFontData> families = const {}]) {
    ByteData load(String n) => File('assets/fonts/$name-$n.ttf').readAsBytesSync().buffer.asByteData();
    return PdfFontData(
        regular: load('Regular'), bold: load('Bold'), italic: load('Italic'), boldItalic: load('BoldItalic'), families: families);
  }

  return family('LiberationSans', {'calibri': family('Carlito'), 'cambria': family('Caladea'), 'times new roman': family('LiberationSerif')});
}

void main() {
  // Built with python-pptx: title slide with a coloured background, a
  // bullet slide with a photo, a slide of shapes and a table slide.
  final bytes = File('test/fixtures/slides.pptx').readAsBytesSync();
  final model = readDocument(bytes, DocFormat.pptx, 'slides');
  List<SlideItem> items(int i) => model.sections[i].canvas!.items;
  Iterable<SlideRun> runs(SlideItem i) =>
      i is SlideShape && i.text != null ? i.text!.paragraphs.expand((p) => p.runs) : const [];

  test('every slide has its look, at the presentation size', () {
    expect(model.sections, hasLength(4));
    for (final s in model.sections) {
      expect(s.canvas, isNotNull);
      expect(s.canvas!.width, closeTo(960, 0.5)); // 13.333 in
      expect(s.canvas!.height, closeTo(540, 0.5)); // 7.5 in
    }
    // Text output still comes from the blocks.
    expect(model.sections[1].name, 'Στόχοι');
  });

  test('background, placeholder positions and text colours', () {
    expect(model.sections[0].canvas!.background!.color, 0xFFEEF4FF);
    final title = items(0).whereType<SlideShape>().firstWhere((s) => runs(s).any((r) => r.text.contains('Ετήσια')));
    // Placed by the title layout, not at the corner.
    expect(title.box.x, greaterThan(50));
    expect(title.box.w, greaterThan(600));
    expect(title.text!.paragraphs.first.align, SlideAlign.center);
    final subtitle = runs(items(0).whereType<SlideShape>().last).first;
    expect(subtitle.color, 0xFFC02040);
    // The theme's fonts: Calibri, drawn with the same-width Carlito.
    expect(subtitle.font, 'calibri');
  });

  test('bullets keep their levels and the photo its frame', () {
    final body = items(1).whereType<SlideShape>().firstWhere((s) => runs(s).any((r) => r.text == 'Πρώτος στόχος'));
    final paras = body.text!.paragraphs;
    expect(paras.map((p) => p.bullet != null), [true, true, true]);
    expect(paras[1].marginLeft, greaterThan(paras[0].marginLeft));
    expect(paras[2].runs.single.bold, isTrue);
    final photo = items(1).whereType<SlidePicture>().single;
    expect(photo.box.x, closeTo(8 * 72, 1));
    expect(photo.box.w, closeTo(4.5 * 72, 1));
    expect(photo.bytes.take(2), [0xFF, 0xD8]);
  });

  test('shapes keep geometry, fill colours and theme styles', () {
    final shapes = items(2).whereType<SlideShape>().where((s) => s.fill != null).toList();
    expect(shapes.map((s) => s.fill!.color).take(4), [0xFFFF8800, 0xFF2266CC, 0xFF22AA55, 0xFFAA22AA]);
    expect(shapes[1].isRect, isFalse); // ellipse
    expect(shapes[0].text!.anchor, SlideAnchor.middle);
    // A shape without its own colours takes the theme's accent 1 and
    // white text from the shape style.
    final themed = shapes.firstWhere((s) => runs(s).any((r) => r.text.startsWith('Προεπιλεγμένο')));
    expect(themed.fill!.mainColor, isNot(0xFFFFFFFF));
    expect(runs(themed).first.color, 0xFFFFFFFF);
    final box = items(2).whereType<SlideShape>().firstWhere((s) => runs(s).any((r) => r.text == 'Πλαίσιο κειμένου'));
    expect(box.fill, isNull);
    expect(box.text!.paragraphs.single.align, SlideAlign.right);
    expect(runs(box).single.size, 28);
  });

  test('tables use the default table style', () {
    final t = items(3).whereType<SlideTable>().single;
    expect(t.columns, hasLength(3));
    expect(t.rows, hasLength(4));
    final header = t.cells[0][0];
    expect(header.text.paragraphs.single.runs.single.text, 'Προϊόν');
    expect(header.text.paragraphs.single.runs.single.bold, isTrue);
    expect(header.fill!.color, isNot(t.cells[1][0].fill!.color));
    // Bands: accent 1 tinted 40% (linear light), as PowerPoint draws it.
    expect(t.cells[1][0].fill!.color, isNot(t.cells[2][0].fill!.color));
  });

  test('PDF output draws the slides at their size with the pictures', () async {
    final out = await writeDocument(model, DocFormat.pdf, ConvertOptions(pdfFonts: fonts()));
    final raw = latin1.decode(out.bytes);
    expect(RegExp(r'/Subtype\s*/Image').allMatches(raw).length, greaterThanOrEqualTo(1));
    // Read back: one page per slide, the text in place.
    final back = readDocument(out.bytes, DocFormat.pdf, 'back');
    final text = back.sections.expand((s) => s.blocks).map((b) => switch (b) {
          ParagraphBlock p => p.text,
          HeadingBlock h => h.text,
          ListItemBlock l => l.text,
          TableBlock t => t.rows.expand((r) => r).map((c) => c.text).join(' '),
          _ => '',
        }).join(' ');
    for (final w in ['Ετήσια παρουσίαση 2026', 'Πρώτος στόχος', 'Σχήμα 3', 'Προϊόν']) {
      expect(text, contains(w));
    }
  });

  test('text output and other formats ignore the canvas', () async {
    final md = utf8.decode((await writeDocument(model, DocFormat.md, const ConvertOptions())).bytes);
    expect(md, contains('Πρώτος στόχος'));
    final docx = await writeDocument(model, DocFormat.docx, const ConvertOptions());
    expect(docx.bytes, isNotEmpty);
  });
}
