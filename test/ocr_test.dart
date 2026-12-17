import 'dart:io';
import 'dart:typed_data';

import 'package:file_converter/core/doc_model.dart';
import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/image_prep.dart';
import 'package:file_converter/core/ocr_text.dart';
import 'package:file_converter/core/pipeline.dart';
import 'package:file_converter/core/readers/pdf_reader.dart';
import 'package:file_converter/services/ocr/ocr_platform_io.dart' as cli;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;

Uint8List fixture() => File('test/fixtures/scan_sample.png').readAsBytesSync();

/// Tesseract output for a page with a title, list and table (--psm 4).
const ocrSample = '''
Αναφορά Πωλήσεων 2026

Αυτή είναι µια δοκιμαστική αναφορά µε πλάγια γράμματα και ελληνικό κεί-
µενο. Mixed English text too.

Στόχοι
+ Αύξηση πωλήσεων κατά 15%
© Ὑπο-στοιχείο ένα
2. Δεύτερο βήμα

Προϊόν          Τεμάχια      Τιμή
Καφές           120          3.5
Τσάι            80           2.25

Τελική παράγραφος.
''';

void main() {
  test('cleans typical Greek OCR slips', () {
    expect(cleanOcrText('µια µε'), 'μια με');
    expect(cleanOcrText('Ὑπο-στοιχείο'), 'Υπο-στοιχείο');
    expect(cleanOcrText('+ Αύξηση\n© Νέα'), '• Αύξηση\n• Νέα');
    expect(cleanOcrText('5 + 3 = 8'), '5 + 3 = 8');
  });

  test('structures recognised text', () {
    final model = ocrTextToModel([ocrSample, 'Δεύτερη σελίδα'], 'scan');
    final blocks = model.allBlocks.toList();
    expect(blocks.whereType<HeadingBlock>().map((h) => h.text), contains('Αναφορά Πωλήσεων 2026'));
    final para = blocks.whereType<ParagraphBlock>().first.text;
    expect(para, 'Αυτή είναι μια δοκιμαστική αναφορά με πλάγια γράμματα και ελληνικό κείμενο. Mixed English text too.');
    final items = blocks.whereType<ListItemBlock>().toList();
    expect(items.map((i) => i.text), ['Αύξηση πωλήσεων κατά 15%', 'Υπο-στοιχείο ένα', 'Δεύτερο βήμα']);
    expect(items.last.ordered, isTrue);
    final table = blocks.whereType<TableBlock>().single;
    expect(table.rows.length, 3);
    expect(table.headerRow, isTrue);
    expect(table.rows[2][2].number, 2.25);
    expect(blocks.whereType<PageBreakBlock>().length, 1);
  });

  test('images are recognised by their signature', () {
    expect(sniffFormat(fixture(), 'photo.dat'), DocFormat.image);
    expect(DocFormat.fromFileName('scan.JPEG'), DocFormat.image);
    expect(() => readDocument(fixture(), DocFormat.image, 'x'), throwsA(isA<NeedsOcrException>()));
  });

  test('images are prepared for OCR', () {
    final jpg = img.encodeJpg(img.Image(width: 400, height: 300)..clear(img.ColorRgb8(200, 30, 30)));
    final pages = prepareForOcr(Uint8List.fromList(jpg));
    final out = img.decodePng(pages.single)!;
    expect(out.width, greaterThanOrEqualTo(1200));
    expect(out.numChannels <= 3 || out.getPixel(0, 0).r == out.getPixel(0, 0).g, isTrue);
  });

  test('phone photos are turned upright from their EXIF orientation', () {
    final upright = img.decodePng(fixture())!;
    // Stored sideways, with the tag that says "rotate 90° to view".
    final sideways = img.copyRotate(upright, angle: -90);
    sideways.exif.imageIfd.orientation = 6;
    final jpg = Uint8List.fromList(img.encodeJpg(sideways));
    final out = img.decodePng(prepareForOcr(jpg).single)!;
    expect(out.width > out.height, upright.width > upright.height);
  });

  test('a PDF of images is reported as a scan', () async {
    final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Image(pw.MemoryImage(fixture()))));
    final pdf = await doc.save();
    expect(() => readDocument(pdf, DocFormat.pdf, 'scan'), throwsA(isA<ScannedPdfException>()));
  });

  test('recognises Greek text with Tesseract', () async {
    final exe = await cli.detectTesseract();
    if (exe == null) {
      markTestSkipped('Tesseract not installed');
      return;
    }
    final png = prepareForOcr(fixture()).single;
    final text = await cli.runTesseract(exe, png, 'assets/tessdata', 'ell+eng');
    final model = ocrTextToModel([text], 'scan');
    final plain = model.plainText;
    expect(plain, contains('Αναφορά Πωλήσεων 2026'));
    expect(plain, contains('Καλύτερη εξυπηρέτηση'));
    expect(plain, contains('δοκιμαστική αναφορά με πλάγια'));
    expect(model.allBlocks.whereType<ListItemBlock>().length, greaterThanOrEqualTo(5));
    expect(model.allBlocks.whereType<TableBlock>(), isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
