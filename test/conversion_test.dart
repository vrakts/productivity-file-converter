import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_converter/core/doc_model.dart';
import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/pipeline.dart';
import 'package:file_converter/core/readers/text_readers.dart';
import 'package:file_converter/core/transforms.dart';
import 'package:flutter_test/flutter_test.dart';

const sampleMarkdown = '''
# Quarterly Report

Intro paragraph with **bold** and *italic* text. Ελληνικό κείμενο: Καλημέρα κόσμε.

## Goals

- First goal
- Second goal
  - Nested goal
- Third goal

1. Step one
2. Step two

## Numbers

| Product | Units | Price |
| --- | --- | --- |
| Coffee | 120 | 3.5 |
| Tea | 80 | 2.25 |

### Closing

Final words & symbols < > "quotes".
''';

PdfFontData fonts() {
  ByteData load(String n) => File('assets/fonts/LiberationSans-$n.ttf').readAsBytesSync().buffer.asByteData();
  return PdfFontData(regular: load('Regular'), bold: load('Bold'), italic: load('Italic'), boldItalic: load('BoldItalic'));
}

Uint8List md() => Uint8List.fromList(utf8.encode(sampleMarkdown));

void main() {
  final options = ConvertOptions(pdfFonts: fonts(), csvAllSheetsAsZip: false);

  group('every format round-trips through every other format', () {
    // Converts markdown to [via], reads it back, and checks the key text.
    for (final via in DocFormat.values.where((f) => f != DocFormat.md && f != DocFormat.image)) {
      test('md -> ${via.extension} -> text', () async {
        final first = await convertBytes(md(), 'report.md', DocFormat.md, via, options);
        expect(first.bytes, isNotEmpty);
        expect(sniffFormat(first.bytes, 'x.${via.extension}'), via);
        final model = readDocument(first.bytes, via, 'report');
        final text = model.plainText;
        expect(text, contains('Coffee'));
        expect(text, contains('2.25'));
        if (via != DocFormat.csv) {
          expect(text, contains('Quarterly Report'));
          expect(text, contains('Second goal'));
          expect(text, contains('Καλημέρα κόσμε'));
        }
      });
    }
  });

  test('every source format can be written to every target', () async {
    // Images need OCR and page rendering from the app: see ocr_test.dart.
    final formats = DocFormat.values.where((f) => f != DocFormat.image);
    for (final from in formats) {
      final source = await convertBytes(md(), 'report.md', DocFormat.md, from, options);
      final src = from == DocFormat.md ? md() : source.bytes;
      for (final to in from.targets.where(formats.contains)) {
        final out = await convertBytes(src, 'report.${from.extension}', from, to, options);
        expect(out.bytes, isNotEmpty, reason: '${from.extension} -> ${to.extension}');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('docx keeps headings, lists, styles and table header', () async {
    final docx = await convertBytes(md(), 'r.md', DocFormat.md, DocFormat.docx, options);
    final model = readDocument(docx.bytes, DocFormat.docx, 'r');
    final blocks = model.allBlocks.toList();
    final h = blocks.whereType<HeadingBlock>().toList();
    expect(h.map((e) => (e.level, e.text)), containsAll([(1, 'Quarterly Report'), (2, 'Goals'), (3, 'Closing')]));
    final items = blocks.whereType<ListItemBlock>().toList();
    expect(items.where((i) => i.level == 1).single.text, 'Nested goal');
    expect(items.where((i) => i.ordered).length, 2);
    final para = blocks.whereType<ParagraphBlock>().first;
    expect(para.runs.any((r) => r.bold && r.text == 'bold'), isTrue);
    expect(para.runs.any((r) => r.italic && r.text == 'italic'), isTrue);
    final table = blocks.whereType<TableBlock>().single;
    expect(table.headerRow, isTrue);
    expect(table.rows[1][1].number, 120);
  });

  test('spreadsheets keep sheets and numbers', () async {
    final model = DocModel(title: 'Book', sections: [
      DocSection(SectionKind.sheet, [
        TableBlock([
          [const Cell('Name', bold: true), const Cell('Age', bold: true)],
          [const Cell('Ana'), Cell.auto('31')],
        ], headerRow: true)
      ], name: 'People'),
      DocSection(SectionKind.sheet, [
        TableBlock([
          [Cell.auto('1.5'), const Cell('x')]
        ])
      ], name: 'Data'),
    ]);
    for (final f in [DocFormat.xlsx, DocFormat.ods]) {
      final w = await writeDocument(model, f, options);
      final back = readDocument(w.bytes, f, 'Book');
      expect(back.sections.map((s) => s.name), ['People', 'Data'], reason: f.name);
      final t = back.sections.first.blocks.single as TableBlock;
      expect(t.rows[1][1].number, 31, reason: f.name);
      expect(t.rows[0][0].bold, isTrue, reason: f.name);
    }
  });

  test('short text next to a table is kept in spreadsheets', () {
    final model = DocModel(title: 'Doc', sections: [
      DocSection(SectionKind.page, [
        ParagraphBlock.text('Note above the table'),
        TableBlock([
          [const Cell('a'), const Cell('b')]
        ]),
      ])
    ]);
    // One table and a little text: one sheet, the text above the table.
    final sheets = toSheets(model);
    expect(sheets.map((s) => s.name), ['Doc']);
    expect(sheets.single.rows.first.single.text, 'Note above the table');
    expect(sheets.single.rows.last.map((c) => c.text), ['a', 'b']);

    // Several tables: one sheet each, and the text in its own sheet.
    final two = DocModel(title: 'Doc', sections: [
      DocSection(SectionKind.page, [
        ParagraphBlock.text('Intro'),
        TableBlock([
          [const Cell('a')]
        ]),
        TableBlock([
          [const Cell('b')]
        ]),
      ])
    ]);
    expect(toSheets(two).map((s) => s.name), ['Table 1', 'Table 2', 'Text']);
  });

  test('a document becomes slides split at headings', () {
    final model = readDocument(md(), DocFormat.md, 'Report');
    final slides = toSlides(model);
    expect(slides.map((s) => s.title), containsAllInOrder(['Quarterly Report', 'Goals', 'Numbers']));
    expect(slides.firstWhere((s) => s.title == 'Numbers').table, isNotNull);
  });

  test('csv with several sheets is zipped', () async {
    final model = DocModel(title: 'B', sections: [
      DocSection(SectionKind.sheet, [TableBlock([[const Cell('a')]])], name: 'One'),
      DocSection(SectionKind.sheet, [TableBlock([[const Cell('b')]])], name: 'Two'),
    ]);
    final w = await writeDocument(model, DocFormat.csv, const ConvertOptions());
    expect(w.extension, 'zip');
  });

  test('csv parser handles quotes, delimiters and BOM', () {
    expect(parseCsv('a;b\n"x;1";"he said ""hi"""\n'), [
      ['a', 'b'],
      ['x;1', 'he said "hi"'],
    ]);
    expect(detectDelimiter('a\tb\tc\n1\t2\t3'), '\t');
    final m = CsvReader().read(Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode('Όνομα,Ηλικία\nΓιώργος,34\n')]), 't');
    final t = m.sections.single.blocks.single as TableBlock;
    expect(t.rows[0][0].text, 'Όνομα');
    expect(t.rows[1][1].number, 34);
    expect(t.headerRow, isTrue);
  });

  test('merge combines several files', () async {
    final docx = await convertBytes(md(), 'a.md', DocFormat.md, DocFormat.docx, options);
    final csv = Uint8List.fromList(utf8.encode('k,v\nalpha,1\n'));
    final merged = await mergeBytes([
      (docx.bytes, 'a.docx', DocFormat.docx),
      (csv, 'b.csv', DocFormat.csv),
    ], 'merged', DocFormat.html, options);
    final html = utf8.decode(merged.bytes);
    expect(html, contains('Quarterly Report'));
    expect(html, contains('alpha'));
  });

  test('rtf reader decodes unicode and code pages', () {
    final rtf = Uint8List.fromList(latin1.encode(
        r"{\rtf1\ansi\ansicpg1253 {\fonttbl{\f0 Arial;}}\pard \b Bold\b0  \'c1\'e8\'h0 \u945?\u946? end\par}"));
    final text = RtfReader().read(rtf, 't').plainText;
    expect(text, contains('Bold'));
    expect(text, contains('Αθ'));
    expect(text, contains('αβ end'));
  });

  test('pdf reader extracts text with spaces and headings', () async {
    final pdf = await convertBytes(md(), 'r.md', DocFormat.md, DocFormat.pdf, options);
    final model = readDocument(pdf.bytes, DocFormat.pdf, 'r');
    final text = model.plainText;
    expect(text, contains('Intro paragraph with bold and italic text.'));
    expect(text, contains('Καλημέρα κόσμε'));
    expect(model.allBlocks.whereType<HeadingBlock>().map((h) => h.text), contains('Quarterly Report'));
    expect(model.allBlocks.whereType<TableBlock>(), isNotEmpty);
  });

  test('format detection uses the file signature', () async {
    final docx = await convertBytes(md(), 'a.md', DocFormat.md, DocFormat.docx, options);
    expect(sniffFormat(docx.bytes, 'misnamed.bin'), DocFormat.docx);
    final odt = await convertBytes(md(), 'a.md', DocFormat.md, DocFormat.odt, options);
    expect(sniffFormat(odt.bytes, 'file.zip'), DocFormat.odt);
    expect(sniffFormat(Uint8List.fromList(utf8.encode('%PDF-1.7')), 'x.txt'), DocFormat.pdf);
    expect(DocFormat.fromFileName('notes.MARKDOWN'), DocFormat.md);
    expect(isLegacyExtension('old.DOC'), isTrue);
  });
}
