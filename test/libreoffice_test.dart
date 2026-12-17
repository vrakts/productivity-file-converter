import 'dart:convert';
import 'dart:typed_data';

import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/pipeline.dart';
import 'package:file_converter/services/libreoffice/libreoffice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs only where LibreOffice is installed.
void main() {
  test('libreOfficeHandles picks the right pairs', () {
    expect(libreOfficeHandles(DocFormat.docx, DocFormat.pdf), isTrue);
    expect(libreOfficeHandles(DocFormat.xlsx, DocFormat.ods), isTrue);
    expect(libreOfficeHandles(DocFormat.docx, DocFormat.xlsx), isFalse);
    expect(libreOfficeHandles(DocFormat.pdf, DocFormat.docx), isFalse);
    expect(libreOfficeHandles(DocFormat.pptx, DocFormat.md), isFalse);
  });

  test('converts docx to pdf and xlsx to ods with LibreOffice', () async {
    final exe = await LibreOffice.detect();
    if (exe == null) {
      markTestSkipped('LibreOffice not installed');
      return;
    }
    final md = Uint8List.fromList(utf8.encode('# Title\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n'));
    final docx = await convertBytes(md, 'd.md', DocFormat.md, DocFormat.docx, const ConvertOptions());
    final pdf = await LibreOffice.convert(
        executable: exe, input: docx.bytes, inputName: 'd.docx', filter: 'pdf', outExtension: 'pdf');
    expect(sniffFormat(pdf, 'd.pdf'), DocFormat.pdf);
    expect(readDocument(pdf, DocFormat.pdf, 'd').plainText, contains('Title'));

    final xlsx = await convertBytes(md, 'd.md', DocFormat.md, DocFormat.xlsx, const ConvertOptions());
    final ods = await LibreOffice.convert(
        executable: exe,
        input: xlsx.bytes,
        inputName: 'd.xlsx',
        filter: loFilter(DocFormat.ods, LoFamily.calc),
        outExtension: 'ods');
    expect(sniffFormat(ods, 'd.ods'), DocFormat.ods);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
