// Office 97-2003 files (.doc, .xls, .ppt) read by the built-in readers,
// without LibreOffice. The fixtures were saved by LibreOffice.
import 'dart:io';
import 'dart:typed_data';

import 'package:file_converter/core/doc_model.dart';
import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/pipeline.dart';
import 'package:file_converter/core/util.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List fixture(String name) {
  final f = File('test/fixtures/legacy/$name');
  final bytes = f.readAsBytesSync();
  return name.endsWith('.gz') ? Uint8List.fromList(gzip.decode(bytes)) : bytes;
}

void main() {
  test('sniffs the format from the compound file streams', () {
    expect(sniffFormat(fixture('sample.doc'), 'x.bin'), DocFormat.docx);
    expect(sniffFormat(fixture('sales.xls'), 'x.bin'), DocFormat.xlsx);
    expect(sniffFormat(fixture('deck.ppt.gz'), 'x.bin'), DocFormat.pptx);
  });

  test('.doc: headings, styles, lists and tables', () {
    final m = readDocument(fixture('sample.doc'), DocFormat.docx, 'sample');
    final blocks = m.sections.single.blocks;
    final h = blocks.whereType<HeadingBlock>().single;
    expect(h.text, 'Τίτλος εγγράφου');
    expect(h.level, 1);

    final p = blocks.whereType<ParagraphBlock>().first;
    expect(p.text, 'Κανονικό έντονο και πλάγιο κείμενο.');
    expect(p.runs.where((r) => r.bold).map((r) => r.text.trim()), ['έντονο']);
    expect(p.runs.where((r) => r.italic).map((r) => r.text.trim()), ['πλάγιο']);

    final items = blocks.whereType<ListItemBlock>().toList();
    expect(items.map((i) => i.text), ['Πρώτο', 'Δεύτερο', 'Ένα', 'Δύο']);
    expect(items.map((i) => i.ordered), [false, false, true, true]);

    final t = blocks.whereType<TableBlock>().single;
    expect(t.rows.map((r) => r.map((c) => c.text).toList()).toList(), [
      ['Είδος', 'Ποσό'],
      ['Καφές', '12'],
      ['', '7'],
    ]);
    expect(t.rows[1][1].number, 12);
    expect((blocks.last as ParagraphBlock).text, 'Τέλος.');
  });

  test('.xls: sheet names, text, numbers and empty cells', () {
    final m = readDocument(fixture('sales.xls'), DocFormat.xlsx, 'sales');
    final sheet = m.sections.single;
    expect(sheet.kind, SectionKind.sheet);
    expect(sheet.name, 'sales');
    final rows = (sheet.blocks.single as TableBlock).rows;
    expect(rows.first.map((c) => c.text), ['Κωδικός', 'Περιγραφή', 'Ποσότητα', 'Τιμή', 'Σύνολο', 'Σημείωση']);
    expect(rows.length, 26);
    expect(rows[1][3].number, 1423.23);
    expect(rows[3][5].text, 'Επείγον');
    expect(rows[7][1].isEmpty, isTrue);
  });

  test('.ppt: slide titles, bullets with levels', () {
    final m = readDocument(fixture('deck.ppt.gz'), DocFormat.pptx, 'deck');
    expect(m.sections.map((s) => s.name), ['Αναφορά Πωλήσεων 2026', 'Στόχοι', 'Πίνακας', 'Πίνακας (cont.)']);
    final goals = m.sections[1].blocks.whereType<ListItemBlock>().toList();
    expect(goals.first.text, 'Αύξηση πωλήσεων κατά 15%');
    expect(goals.where((i) => i.level == 1).map((i) => i.text), ['Υπο-στοιχείο ένα', 'Υπο-στοιχείο δύο']);
  });

  test('legacy files convert to every modern format', () async {
    for (final (name, from) in [
      ('sample.doc', DocFormat.docx),
      ('sales.xls', DocFormat.xlsx),
      ('deck.ppt.gz', DocFormat.pptx),
    ]) {
      for (final to in [DocFormat.docx, DocFormat.xlsx, DocFormat.pptx, DocFormat.odt, DocFormat.md]) {
        final out = await convertBytes(fixture(name), name, from, to, const ConvertOptions());
        expect(out.bytes, isNotEmpty, reason: '$name → ${to.extension}');
      }
    }
  });

  test('a damaged compound file gives a clear error', () {
    final bytes = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, ...List.filled(600, 0)]);
    expect(() => readDocument(bytes, DocFormat.docx, 'x'), throwsA(isA<ConversionException>()));
  });
}
