/// High-fidelity conversion through a local LibreOffice installation
/// (desktop only). On other platforms every call reports "not available".
library;

import '../../core/formats.dart';

export 'libreoffice_stub.dart' if (dart.library.io) 'libreoffice_io.dart';

enum LoFamily { writer, calc, impress }

LoFamily? loFamily(DocFormat f) => switch (f) {
      DocFormat.docx || DocFormat.odt || DocFormat.rtf || DocFormat.txt || DocFormat.html => LoFamily.writer,
      DocFormat.xlsx || DocFormat.ods || DocFormat.csv => LoFamily.calc,
      DocFormat.pptx || DocFormat.odp => LoFamily.impress,
      _ => null,
    };

/// Whether LibreOffice gives a better result than the built-in engine for
/// this pair. LibreOffice keeps layout, images and styles, but cannot move
/// content between families (e.g. Word to Excel); PDF input is handled
/// better by the built-in text extraction.
bool libreOfficeHandles(DocFormat from, DocFormat to, {bool legacySource = false}) {
  final fam = loFamily(from);
  if (fam == null) return false;
  if (to == DocFormat.pdf) return true;
  if (to == DocFormat.md) return false;
  if (to == DocFormat.html) return fam != LoFamily.impress;
  if (from == DocFormat.html || from == DocFormat.txt) {
    // Plain sources gain nothing from LibreOffice except for PDF.
    return legacySource;
  }
  return loFamily(to) == fam;
}

/// The `--convert-to` argument for a target format.
String loFilter(DocFormat to, LoFamily family) => switch (to) {
      DocFormat.csv => 'csv:Text - txt - csv (StarCalc):44,34,76,1',
      DocFormat.txt => 'txt:Text (encoded):UTF8',
      DocFormat.html => family == LoFamily.calc ? 'html:HTML (StarCalc)' : 'html:XHTML Writer File:UTF8',
      DocFormat.pdf => 'pdf',
      DocFormat.docx => 'docx:MS Word 2007 XML',
      DocFormat.odt => 'odt:writer8',
      DocFormat.xlsx => 'xlsx:Calc MS Excel 2007 XML',
      DocFormat.pptx => 'pptx:Impress MS PowerPoint 2007 XML',
      _ => to.extension,
    };
