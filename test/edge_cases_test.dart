import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_converter/core/doc_model.dart';
import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/pipeline.dart';
import 'package:file_converter/core/readers/text_readers.dart';
import 'package:file_converter/core/transforms.dart';
import 'package:file_converter/core/util.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

PdfFontData fonts() {
  ByteData load(String n) => File('assets/fonts/LiberationSans-$n.ttf').readAsBytesSync().buffer.asByteData();
  return PdfFontData(regular: load('Regular'), bold: load('Bold'), italic: load('Italic'), boldItalic: load('BoldItalic'));
}

void main() {
  final options = ConvertOptions(pdfFonts: fonts());

  group('numbers', () {
    test('codes that look numeric stay text', () {
      expect(Cell.auto('007').number, isNull);
      expect(Cell.auto('12E3').number, isNull);
      expect(Cell.auto('1234567890123456789').number, isNull);
      expect(Cell.auto('+30691').number, isNull);
      expect(Cell.auto('0').number, 0);
      expect(Cell.auto('0.5').number, 0.5);
      expect(Cell.auto('-12.25').number, -12.25);
      expect(Cell.auto('6912345678').number, 6912345678);
    });

    test('Greek and English thousands separators are read per table', () {
      final greek = readDocument(bytes('Είδος;Τιμή;Ποσό\nΚαφές;3,50;1.234,50\nΤσάι;2,25;12.000,00\n'), DocFormat.csv, 't');
      final g = greek.sections.single.blocks.single as TableBlock;
      expect(g.rows[1][1].number, 3.5);
      expect(g.rows[1][2].number, 1234.5);
      expect(g.rows[2][2].number, 12000);
      expect(g.rows[1][2].text, '1.234,50');

      final english = readDocument(bytes('item,amount\na,"1,234.50"\nb,"12,000"\n'), DocFormat.csv, 't');
      final e = english.sections.single.blocks.single as TableBlock;
      expect(e.rows[1][1].number, 1234.5);
      expect(e.rows[2][1].number, 12000);

      // "1.234" alone could be either: left as the plain number it reads as.
      final plain = readDocument(bytes('a,b\nx,1.234\n'), DocFormat.csv, 't');
      expect((plain.sections.single.blocks.single as TableBlock).rows[1][1].number, 1.234);
    });
  });

  group('PDF tables', () {
    test('a spreadsheet PDF keeps its columns, empty cells and header', () {
      final model = readDocument(File('test/fixtures/spreadsheet.pdf').readAsBytesSync(), DocFormat.pdf, 's');
      final table = model.allBlocks.whereType<TableBlock>().single;
      expect(table.rows.first.map((c) => c.text), ['Κωδικός', 'Περιγραφή', 'Ποσότητα', 'Τιμή', 'Σύνολο', 'Σημείωση']);
      expect(table.headerRow, isTrue);
      expect(table.rows.length, 26);
      expect(table.rows.every((r) => r.length == 6), isTrue);
      expect(table.rows[7].map((c) => c.text), ['7', '', '15', '2233.35', '33500.25', '']);
      expect(table.rows[3][5].text, 'Επείγον');
      expect(table.rows[1][3].number, 1423.23);
    });

    test('tables written by this app are read back by column', () async {
      final md = bytes('# T\n\n| Name | Qty | Price |\n| --- | --- | --- |\n| Coffee beans | 120 | 3.5 |\n'
          '| Tea | | 2.25 |\n| Orange juice | 45 | 4 |\n');
      final pdf = await convertBytes(md, 't.md', DocFormat.md, DocFormat.pdf, options);
      final table = readDocument(pdf.bytes, DocFormat.pdf, 't').allBlocks.whereType<TableBlock>().single;
      expect(table.rows.map((r) => r.map((c) => c.text).toList()), [
        ['Name', 'Qty', 'Price'],
        ['Coffee beans', '120', '3.5'],
        ['Tea', '', '2.25'],
        ['Orange juice', '45', '4'],
      ]);
    });

    test('a table over several pages becomes one sheet', () {
      final model = readDocument(File('test/fixtures/multipage_sheet.pdf').readAsBytesSync(), DocFormat.pdf, 'long');
      final sheets = toSheets(model);
      expect(sheets.length, 1);
      final rows = sheets.single.rows;
      final header = sheets.single.headerRow!;
      expect(rows[header].map((c) => c.text), ['Κωδικός', 'Περιγραφή', 'Ποσότητα', 'Τιμή', 'Σημείωση']);
      final codes = rows.skip(header + 1).map((r) => r.first.text).toList();
      expect(codes, [for (var i = 1; i <= 120; i++) 'A${i.toString().padLeft(4, '0')}']);
      // Notes stay in their column on every page.
      expect(rows.firstWhere((r) => r.first.text == 'A0055')[4].text, 'Ναι');
      expect(rows.where((r) => r.isNotEmpty && r.first.text == 'Κωδικός').length, 1);
    });

    test('a header repeated on each page is kept once', () async {
      final csv = StringBuffer('Code,Name,Qty\n');
      for (var i = 1; i <= 150; i++) {
        csv.writeln('C$i,Item $i,${i * 3}');
      }
      final pdf = await convertBytes(bytes(csv.toString()), 'items.csv', DocFormat.csv, DocFormat.pdf, options);
      final model = readDocument(pdf.bytes, DocFormat.pdf, 'items');
      final table = model.allBlocks.whereType<TableBlock>().single;
      expect(table.rows.where((r) => r.first.text == 'Code').length, 1);
      expect(table.rows.length, 151);
      expect(table.rows.last.map((c) => c.text), ['C150', 'Item 150', '450']);
    });

    test('a workbook survives Excel -> PDF -> Word -> Excel', () async {
      final notes = [
        'Copper solid core for fixed installation; LSZH jacket where reduced smoke/halogen is required.',
        'Stranded CCA is not a preferred permanent-installation or PoE cable.',
        'Small safety-net choice, more installation-oriented quality than CCA.',
      ];
      final items = DocSection(SectionKind.sheet, [
        TableBlock([
          [for (final h in ['Group', 'Manufacturer Code', 'Title / Mini Description', 'Color', 'CAT', 'Notes', 'Product page link', 'Data status']) Cell(h, bold: true)],
          for (var i = 0; i < 70; i++)
            [
              Cell(i.isEven ? 'Bulk CAT6 outdoor' : 'Patch cord CAT5e'),
              Cell('UPC-${5000 + i}E-SO-LSZH'),
              Cell('CAT6 UTP LAN cable, stranded, ${i + 1} m, black'),
              Cell(i % 3 == 0 ? 'Not stated' : 'Grey'),
              Cell(i.isEven ? 'CAT5e' : 'CAT6A'),
              Cell(notes[i % 3]),
              const Cell('https://www.cablexpert.nl/products.aspx?lang=en&sg=242'),
              Cell(i % 4 == 0 ? 'Category listing' : 'Catalog listing'),
            ],
        ], headerRow: true)
      ], name: '01_Assortment');
      final guide = DocSection(SectionKind.sheet, [
        TableBlock([
          [const Cell('Topic', bold: true), const Cell('Guidance', bold: true)],
          for (var i = 0; i < 12; i++) [Cell('Topic $i'), Cell('${notes[i % 3]} Check the datasheet.')],
        ], headerRow: true)
      ], name: '04_Technical_Guide');
      final xlsx = await writeDocument(DocModel(title: 'Assortment', sections: [items, guide]), DocFormat.xlsx, options);
      final pdf = await convertBytes(xlsx.bytes, 'a.xlsx', DocFormat.xlsx, DocFormat.pdf, options);
      final docx = await convertBytes(pdf.bytes, 'a.pdf', DocFormat.pdf, DocFormat.docx, options);
      final back = readDocument((await convertBytes(docx.bytes, 'a.docx', DocFormat.docx, DocFormat.xlsx, options)).bytes,
          DocFormat.xlsx, 'a');
      expect(back.sections.map((s) => s.name), ['01_Assortment', '04_Technical_Guide']);
      String norm(String v) => v.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
      for (final (i, original) in [items, guide].indexed) {
        final a = (original.blocks.single as TableBlock).rows;
        final b = (back.sections[i].blocks.single as TableBlock).rows;
        expect(b.length, a.length, reason: original.name);
        for (var r = 0; r < a.length; r++) {
          expect([for (final c in b[r]) norm(c.text)], [for (final c in a[r]) norm(c.text)], reason: '${original.name} row $r');
        }
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('lists and justified prose are not mistaken for tables', () async {
      final text = List.filled(40, 'Μια αρκετά μεγάλη πρόταση για να γεμίσει τη γραμμή με κείμενο.').join(' ');
      final md = bytes('# Doc\n\n$text\n\n- one item\n- two items here\n- three\n\n1. first\n2. second\n3. third\n');
      final pdf = await convertBytes(md, 't.md', DocFormat.md, DocFormat.pdf, options);
      final model = readDocument(pdf.bytes, DocFormat.pdf, 't');
      expect(model.allBlocks.whereType<TableBlock>(), isEmpty);
      expect(model.allBlocks.whereType<ListItemBlock>().length, 6);
    });
  });

  group('large content', () {
    test('a huge table cell does not hang the PDF writer', () async {
      final model = DocModel(title: 't', sections: [
        DocSection(SectionKind.sheet, [
          TableBlock([
            [const Cell('a'), Cell(List.filled(20000, 'λέξη').join(' '))],
            [const Cell('b'), Cell('x' * 40000)],
          ])
        ], name: 's'),
      ]);
      final w = await writeDocument(model, DocFormat.pdf, options).timeout(const Duration(seconds: 30));
      expect(w.bytes, isNotEmpty);
    });

    test('a long list item spans pages in PDF', () async {
      final md = bytes('# L\n\n- ${List.filled(3000, 'word').join(' ')}\n');
      final pdf = await convertBytes(md, 'l.md', DocFormat.md, DocFormat.pdf, options);
      expect(readDocument(pdf.bytes, DocFormat.pdf, 'l').plainText.split('word').length, greaterThan(2900));
    });

    test('long slide text is split over slides and nothing is lost', () async {
      final text = List.filled(400, 'Πρόταση με κείμενο.').join(' ');
      final model = DocModel(title: 'p', sections: [
        DocSection(SectionKind.slide, [ParagraphBlock.text(text)], name: 'Μεγάλη'),
      ]);
      final slides = toSlides(model);
      expect(slides.length, greaterThan(5));
      expect(slides.map((s) => s.blocks.map((b) => (b as ParagraphBlock).text).join(' ')).join(' '), text);
      final pdf = await writeDocument(model, DocFormat.pdf, options);
      final back = readDocument(pdf.bytes, DocFormat.pdf, 'p').plainText;
      expect('Πρόταση'.allMatches(back).length, 400);
    });

    test('xlsx cells stay within Excel limits', () async {
      final model = DocModel(title: 't', sections: [
        DocSection(SectionKind.sheet, [
          TableBlock([
            [Cell('x' * 40000)]
          ])
        ], name: 'History'),
      ]);
      final w = await writeDocument(model, DocFormat.xlsx, options);
      final back = readDocument(w.bytes, DocFormat.xlsx, 't');
      expect(back.sections.single.name, isNot('History'));
      expect((back.sections.single.blocks.single as TableBlock).rows.single.single.text.length, 32767);
    });
  });

  group('readers', () {
    test('HTML rowspan and colspan keep cells in their columns', () {
      final m = HtmlReader().read(
          bytes('<table><tr><td rowspan=2>A</td><td>B</td><td>C</td></tr><tr><td>D</td><td>E</td></tr>'
              '<tr><td colspan=2>F</td><td>G</td></tr></table>'),
          't');
      final t = m.allBlocks.whereType<TableBlock>().single;
      expect(t.rows.map((r) => r.map((c) => c.text).toList()), [
        ['A', 'B', 'C'],
        ['', 'D', 'E'],
        ['F', '', 'G'],
      ]);
    });

    test('Word text boxes are read once', () {
      const w = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
          'xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" '
          'xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" '
          'xmlns:v="urn:schemas-microsoft-com:vml"';
      const box = '<w:txbxContent><w:p><w:r><w:t>Inside the box</w:t></w:r></w:p></w:txbxContent>';
      final doc = '<?xml version="1.0"?><w:document $w><w:body><w:p><w:r><w:t>Before</w:t></w:r>'
          '<w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><wps:txbx>$box</wps:txbx></w:drawing></mc:Choice>'
          '<mc:Fallback><w:pict><v:textbox>$box</v:textbox></w:pict></mc:Fallback></mc:AlternateContent></w:r></w:p>'
          '</w:body></w:document>';
      final zip = ZipBuilder()
        ..addString('[Content_Types].xml', '<Types/>')
        ..addString('word/document.xml', doc);
      final text = readDocument(zip.build(), DocFormat.docx, 'd').plainText;
      expect('Inside the box'.allMatches(text).length, 1);
      expect(text, contains('Before'));
    });

    test('.xls and .doc files that are really HTML or text are not treated as legacy binaries', () {
      expect(sniffFormat(bytes('<html><body><table><tr><td>1</td></tr></table></body></html>'), 'report.xls'),
          DocFormat.html);
      expect(sniffFormat(bytes('a\tb\n1\t2\n'), 'export.xls'), DocFormat.csv);
      expect(sniffFormat(bytes(r'{\rtf1\ansi hello}'), 'letter.doc'), DocFormat.rtf);
      expect(isOleBytes(bytes('<html>')), isFalse);
    });
  });
}
