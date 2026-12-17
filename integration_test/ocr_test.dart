
import 'package:file_converter/app/settings.dart';
import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/pipeline.dart';
import 'package:file_converter/services/converter_service.dart';
import 'package:file_converter/services/ocr/ocr_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

/// Runs in the real app on a device or desktop, with the native OCR and
/// page rendering plugins:
///   flutter test integration_test -d linux   (or -d macos, an emulator…)
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late ConverterService converter;
  late Uint8List scan;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'engine': EngineMode.builtin.index});
    final settings = SettingsController();
    await settings.load();
    converter = ConverterService(settings, OcrService());
    await converter.init();
    final data = await rootBundle.load('integration_test/scan_sample.png');
    scan = data.buffer.asUint8List();
  });

  testWidgets('image to Word with OCR', (tester) async {
    final out = await converter.convert(bytes: scan, name: 'scan.png', from: DocFormat.image, to: DocFormat.docx);
    expect(out.engine, startsWith('OCR'));
    final text = readDocument(out.bytes, DocFormat.docx, 'scan').plainText;
    expect(text, contains('Αναφορά Πωλήσεων 2026'));
    expect(text, contains('Καλύτερη εξυπηρέτηση'));
  });

  testWidgets('scanned PDF to text with OCR', (tester) async {
    final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Image(pw.MemoryImage(scan))));
    final pdf = await doc.save();
    final out = await converter.convert(bytes: pdf, name: 'scan.pdf', from: DocFormat.pdf, to: DocFormat.txt);
    expect(out.engine, startsWith('OCR'));
    expect(readDocument(out.bytes, DocFormat.txt, 's').plainText, contains('Πωλήσεων'));
  });

  testWidgets('a PDF with text pages and scanned pages keeps both', (tester) async {
    final doc = pw.Document()
      ..addPage(pw.Page(build: (_) => pw.Text('Typed page with text')))
      ..addPage(pw.Page(build: (_) => pw.Image(pw.MemoryImage(scan))));
    final out = await converter.convert(bytes: await doc.save(), name: 'mixed.pdf', from: DocFormat.pdf, to: DocFormat.txt);
    final text = readDocument(out.bytes, DocFormat.txt, 'm').plainText;
    expect(text, contains('Typed page with text'));
    expect(text, contains('Πωλήσεων'));
    expect(out.notes, contains('ocr'));
  });

  testWidgets('document to images', (tester) async {
    final md = Uint8List.fromList('# Title\n\nText\n\n***\n\nSecond page'.codeUnits);
    final out = await converter.convert(bytes: md, name: 'doc.md', from: DocFormat.md, to: DocFormat.image);
    expect(out.fileName, 'doc.zip');
    expect(sniffFormat(out.bytes, 'x.zip'), isNull);
    final one = await converter.convert(bytes: Uint8List.fromList('# One page'.codeUnits), name: 'one.md', from: DocFormat.md, to: DocFormat.image);
    expect(one.fileName, 'one.png');
    expect(sniffFormat(one.bytes, 'x'), DocFormat.image);
  });
}
