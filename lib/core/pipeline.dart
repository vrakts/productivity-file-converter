/// Pure Dart conversion pipeline: file bytes -> [DocModel] -> file bytes.
///
/// Has no Flutter dependency so it can run in an isolate, in tests or in a
/// command line tool.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'doc_model.dart';
import 'formats.dart';
import 'readers/docx_reader.dart';
import 'readers/odf_reader.dart';
import 'readers/pdf_reader.dart';
import 'readers/cfb.dart';
import 'readers/doc_reader.dart';
import 'readers/ppt_reader.dart';
import 'readers/pptx_reader.dart';
import 'readers/text_readers.dart';
import 'readers/xls_reader.dart';
import 'readers/xlsx_reader.dart';
import 'transforms.dart';
import 'util.dart';
import 'writers/docx_writer.dart';
import 'writers/odf_writer.dart';
import 'writers/pdf_writer.dart';
import 'writers/pptx_writer.dart';
import 'writers/text_writers.dart';
import 'writers/xlsx_writer.dart';

export 'writers/pdf_writer.dart' show PdfFontData, PdfPageSize;

class ConvertOptions {
  const ConvertOptions({
    this.pdfPageSize = PdfPageSize.a4,
    this.csvDelimiter = ',',
    this.csvBom = true,
    this.csvAllSheetsAsZip = true,
    this.pdfFonts,
  });

  final PdfPageSize pdfPageSize;
  final String csvDelimiter;
  final bool csvBom;
  final bool csvAllSheetsAsZip;
  final PdfFontData? pdfFonts;
}

/// Detects the real format from the file signature, falling back to the
/// extension. Helps with misnamed files.
DocFormat? sniffFormat(Uint8List bytes, String fileName) {
  final byExt = DocFormat.fromFileName(fileName);
  if (isImageBytes(bytes)) return DocFormat.image;
  if (bytes.length >= 4 && bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46) {
    return DocFormat.pdf;
  }
  if (bytes.length >= 5 && String.fromCharCodes(bytes.sublist(0, 5)) == '{\\rtf') {
    return DocFormat.rtf;
  }
  if (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    // Zip package: look at the parts.
    try {
      final pkg = ZipPackage(bytes);
      final mime = pkg.text('mimetype')?.trim();
      if (mime != null) {
        if (mime.endsWith('opendocument.text')) return DocFormat.odt;
        if (mime.endsWith('opendocument.spreadsheet')) return DocFormat.ods;
        if (mime.endsWith('opendocument.presentation')) return DocFormat.odp;
      }
      if (pkg.has('word/document.xml')) return DocFormat.docx;
      if (pkg.has('xl/workbook.xml')) return DocFormat.xlsx;
      if (pkg.has('ppt/presentation.xml')) return DocFormat.pptx;
    } catch (_) {}
  }
  if (isOleBytes(bytes)) {
    // Office 97-2003 (.doc/.xls/.ppt): read by the built-in legacy readers
    // under the modern format's name, or by LibreOffice when installed.
    return legacyFormatOf(bytes);
  }
  if (byExt == null || isLegacyExtension(fileName)) {
    // Web pages saved as .xls/.doc (common report exports) and
    // tab separated text saved as .xls.
    final head = latin1.decode(bytes.sublist(0, bytes.length.clamp(0, 2048)), allowInvalid: true)
        .toLowerCase()
        .trimLeft();
    final bare = head.startsWith('\u00ef\u00bb\u00bf') ? head.substring(3) : head;
    if (bare.startsWith('<!doctype html') || bare.contains('<html') || bare.startsWith('<table')) {
      return DocFormat.html;
    }
    if (fileName.toLowerCase().endsWith('.xls') && !bytes.take(2048).any((b) => b == 0) &&
        (bare.contains('\t') || bare.contains(';') || bare.contains(','))) {
      return DocFormat.csv;
    }
  }
  return byExt;
}

/// The modern format matching an Office 97-2003 file, from its streams.
DocFormat? legacyFormatOf(Uint8List bytes) {
  try {
    final names = CompoundFile(bytes).streamNames.map((n) => n.toLowerCase()).toSet();
    if (names.contains('powerpoint document')) return DocFormat.pptx;
    if (names.contains('worddocument')) return DocFormat.docx;
    if (names.contains('workbook') || names.contains('book')) return DocFormat.xlsx;
  } catch (_) {}
  return null;
}

/// The OLE compound file signature of old .doc/.xls/.ppt files.
bool isOleBytes(Uint8List b) =>
    b.length >= 8 && b[0] == 0xD0 && b[1] == 0xCF && b[2] == 0x11 && b[3] == 0xE0;

/// Legacy binary Office formats (.doc, .xls, .ppt), read by the built-in
/// legacy readers or LibreOffice. Maps the extension to the modern format.
const legacyFormats = {'doc': DocFormat.docx, 'xls': DocFormat.xlsx, 'ppt': DocFormat.pptx};

/// Recognises PNG, JPEG, GIF, BMP, TIFF and WebP by their signature.
bool isImageBytes(Uint8List b) {
  bool starts(List<int> sig, [int at = 0]) {
    if (b.length < at + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (b[at + i] != sig[i]) return false;
    }
    return true;
  }

  return starts(const [0x89, 0x50, 0x4E, 0x47]) || // PNG
      starts(const [0xFF, 0xD8, 0xFF]) || // JPEG
      starts(const [0x47, 0x49, 0x46, 0x38]) || // GIF
      starts(const [0x42, 0x4D]) && b.length > 26 || // BMP
      starts(const [0x49, 0x49, 0x2A, 0x00]) || // TIFF (little endian)
      starts(const [0x4D, 0x4D, 0x00, 0x2A]) || // TIFF (big endian)
      (starts(const [0x52, 0x49, 0x46, 0x46]) && starts(const [0x57, 0x45, 0x42, 0x50], 8)); // WebP
}

/// Images need text recognition (OCR), which runs outside the pure Dart
/// pipeline: see the app's OCR service.
class NeedsOcrException extends ConversionException {
  NeedsOcrException() : super('Images need text recognition (OCR), which is not available here.');
}

DocModel readDocument(Uint8List bytes, DocFormat format, String title, {String? csvDelimiter}) {
  if (bytes.isEmpty) throw ConversionException('The file is empty.');
  final model = _read(bytes, format, title, csvDelimiter);
  // Spreadsheets carry typed numbers; tables from text need parsing.
  return format == DocFormat.xlsx || format == DocFormat.ods ? model : withLocaleNumbersIn(model);
}

DocModel _read(Uint8List bytes, DocFormat format, String title, String? csvDelimiter) {
  return switch (format) {
    DocFormat.docx => isOleBytes(bytes) ? DocReader().read(bytes, title) : DocxReader().read(bytes, title),
    DocFormat.xlsx => isOleBytes(bytes) ? XlsReader().read(bytes, title) : XlsxReader().read(bytes, title),
    DocFormat.pptx => isOleBytes(bytes) ? PptReader().read(bytes, title) : PptxReader().read(bytes, title),
    DocFormat.odt || DocFormat.ods || DocFormat.odp => OdfReader().read(bytes, title),
    DocFormat.pdf => PdfReader().read(bytes, title),
    DocFormat.rtf => RtfReader().read(bytes, title),
    DocFormat.csv => CsvReader().read(bytes, title, delimiter: csvDelimiter),
    DocFormat.html => HtmlReader().read(bytes, title),
    DocFormat.md => MarkdownReader().read(bytes, title),
    DocFormat.txt => TxtReader().read(bytes, title),
    DocFormat.image => throw NeedsOcrException(),
  };
}

class WriteResult {
  WriteResult(this.bytes, this.extension, this.mime);
  final Uint8List bytes;
  final String extension;
  final String mime;
}

Future<WriteResult> writeDocument(DocModel model, DocFormat format, ConvertOptions o) async {
  if (format == DocFormat.csv && o.csvAllSheetsAsZip) {
    final w = CsvWriter(delimiter: o.csvDelimiter, bom: o.csvBom);
    final sheets = w.writeAll(model);
    if (sheets.length > 1) {
      final zip = ZipBuilder();
      final used = <String>{};
      for (final (name, bytes) in sheets) {
        var n = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        var k = 2;
        final base = n;
        while (!used.add(n.toLowerCase())) {
          n = '$base ($k)';
          k++;
        }
        zip.addBytes('$n.csv', bytes);
      }
      return WriteResult(zip.build(), 'zip', 'application/zip');
    }
  }
  final bytes = switch (format) {
    DocFormat.docx => DocxWriter().write(model),
    DocFormat.xlsx => XlsxWriter().write(model),
    DocFormat.pptx => PptxWriter().write(model),
    DocFormat.odt => OdfWriter(OdfKind.text).write(model),
    DocFormat.ods => OdfWriter(OdfKind.spreadsheet).write(model),
    DocFormat.odp => OdfWriter(OdfKind.presentation).write(model),
    DocFormat.pdf => await PdfWriter(fonts: o.pdfFonts, pageSize: o.pdfPageSize).write(model),
    DocFormat.rtf => RtfWriter().write(model),
    DocFormat.csv => CsvWriter(delimiter: o.csvDelimiter, bom: o.csvBom).write(model),
    DocFormat.html => HtmlWriter().write(model),
    DocFormat.md => MarkdownWriter().write(model),
    DocFormat.txt => TxtWriter().write(model),
    // Rasterising pages needs a platform renderer: the app writes a PDF and
    // turns its pages into images.
    DocFormat.image => throw ConversionException('Image output needs the app (page rendering).'),
  };
  return WriteResult(bytes, format.extension, format.mime);
}

/// Full built-in conversion of one file.
Future<WriteResult> convertBytes(
    Uint8List bytes, String fileName, DocFormat from, DocFormat to, ConvertOptions o) async {
  final model = readDocument(bytes, from, baseName(fileName));
  return writeDocument(model, to, o);
}

/// Reads several files and writes them as one document.
Future<WriteResult> mergeBytes(
    List<(Uint8List, String, DocFormat)> files, String title, DocFormat to, ConvertOptions o) async {
  final models = [
    for (final (bytes, name, from) in files) readDocument(bytes, from, baseName(name)),
  ];
  return writeDocument(mergeModels(title, models), to, o);
}

/// Notes about what the built-in engine cannot keep for a conversion.
List<String> conversionCaveats(DocFormat from, DocFormat to) {
  final notes = <String>[];
  if (from == DocFormat.pdf) notes.add('pdfSource');
  if (from == DocFormat.image) notes.add('ocr');
  if (to == DocFormat.image) notes.add('imageOutput');
  if (from.category != to.category &&
      to.category != FormatCategory.pdf &&
      to.category != FormatCategory.text &&
      to.category != FormatCategory.image &&
      from.category != FormatCategory.text &&
      from.category != FormatCategory.image) {
    notes.add('shapeChange');
  }
  if (from == DocFormat.csv || to == DocFormat.csv) notes.add('csvValuesOnly');
  return notes;
}

bool isLegacyExtension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot >= 0 && legacyFormats.containsKey(fileName.substring(dot + 1).toLowerCase());
}

DocModel emptyModel(String title) => DocModel(title: title, sections: []);
