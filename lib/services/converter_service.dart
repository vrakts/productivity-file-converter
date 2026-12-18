import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../app/settings.dart';
import '../core/doc_model.dart';
import '../core/formats.dart';
import '../core/image_prep.dart';
import '../core/ocr_text.dart';
import '../core/pipeline.dart';
import '../core/transforms.dart' show mergeModels;
import '../core/readers/pdf_reader.dart' show PdfPages, PdfReader, assemblePdfPages;
import '../core/util.dart';
import 'libreoffice/libreoffice.dart';
import 'ocr/ocr_service.dart';

class ConversionOutput {
  ConversionOutput({
    required this.bytes,
    required this.fileName,
    required this.mime,
    required this.engine,
    this.notes = const [],
  });

  final Uint8List bytes;
  final String fileName;
  final String mime;
  final String engine;
  final List<String> notes;
}

/// Picks an engine for each conversion and runs it off the UI thread.
class ConverterService extends ChangeNotifier {
  ConverterService(this.settings, this.ocr);

  final SettingsController settings;
  final OcrService ocr;

  PdfFontData? _fonts;
  String? libreOfficeExecutable;
  bool detecting = false;

  bool get libreOfficeSupported => LibreOffice.supportedPlatform;
  bool get libreOfficeAvailable => libreOfficeExecutable != null;

  Future<void> init() async {
    await Future.wait([_loadFonts(), detectLibreOffice(), ocr.init()]);
  }

  Future<void> _loadFonts() async {
    try {
      Future<PdfFontData> family(String name, [Map<String, PdfFontData> families = const {}]) async {
        Future<ByteData> f(String n) => rootBundle.load('assets/fonts/$name-$n.ttf');
        return PdfFontData(
          regular: await f('Regular'),
          bold: await f('Bold'),
          italic: await f('Italic'),
          boldItalic: await f('BoldItalic'),
          families: families,
        );
      }

      _fonts = await family('LiberationSans', {
        'calibri': await family('Carlito'),
        'cambria': await family('Caladea'),
        'times new roman': await family('LiberationSerif'),
      });
    } catch (_) {
      _fonts = null; // Falls back to Helvetica.
    }
  }

  Future<void> detectLibreOffice() async {
    detecting = true;
    notifyListeners();
    try {
      libreOfficeExecutable = await LibreOffice.detect(settings.libreOfficePath);
    } catch (_) {
      libreOfficeExecutable = null;
    }
    detecting = false;
    notifyListeners();
  }

  bool _useLibreOffice(DocFormat from, DocFormat to, {required bool legacy}) {
    if (!libreOfficeAvailable) return false;
    return switch (settings.engine) {
      EngineMode.builtin => false,
      EngineMode.libreoffice || EngineMode.auto => libreOfficeHandles(from, to, legacySource: legacy),
    };
  }

  /// Converts one file.
  Future<ConversionOutput> convert({
    required Uint8List bytes,
    required String name,
    required DocFormat from,
    required DocFormat to,
    bool legacy = false,
  }) async {
    final title = baseName(name);
    final options = settings.options(_fonts);

    if (_useLibreOffice(from, to, legacy: legacy)) {
      final out = await LibreOffice.convert(
        executable: libreOfficeExecutable!,
        input: bytes,
        inputName: name,
        filter: loFilter(to, loFamily(from)!),
        outExtension: to.extension,
      );
      return ConversionOutput(bytes: out, fileName: '$title.${to.extension}', mime: to.mime, engine: 'LibreOffice');
    }

    var source = bytes;
    var engine = 'Built-in';
    var legacyBuiltin = false;
    if (legacy) {
      // Old binary formats: with LibreOffice they are first turned into the
      // modern format; otherwise the built-in .doc/.xls/.ppt readers keep
      // the text, tables and slides.
      legacyBuiltin = true;
      if (libreOfficeAvailable && settings.engine != EngineMode.builtin) {
        try {
          source = await LibreOffice.convert(
            executable: libreOfficeExecutable!,
            input: bytes,
            inputName: name,
            filter: loFilter(from, loFamily(from)!),
            outExtension: from.extension,
          );
          engine = 'LibreOffice + Built-in';
          legacyBuiltin = false;
        } catch (_) {
          source = bytes;
        }
      }
    }

    final notes = [
      if (legacyBuiltin) 'legacyBuiltin',
      ...conversionCaveats(from, to),
      // PowerPoint slides are drawn as they look; other sources keep their
      // content in the built-in layout.
      if (from == DocFormat.pptx && !legacy && (to == DocFormat.pdf || to == DocFormat.image))
        'slidesDrawn'
      else if (to != DocFormat.txt && to != DocFormat.csv && to != DocFormat.md && to != DocFormat.image &&
          from != DocFormat.pdf && from != DocFormat.image && from.category != FormatCategory.text)
        'builtinFidelity',
    ];

    // Images as output: render PDF pages. A PDF source (or a LibreOffice PDF
    // of an office file) keeps its exact look; anything else goes through the
    // built-in PDF writer first.
    if (to == DocFormat.image) {
      Uint8List pdf;
      if (from == DocFormat.pdf) {
        pdf = source;
      } else if (libreOfficeAvailable && settings.engine != EngineMode.builtin && loFamily(from) != null) {
        pdf = await LibreOffice.convert(
            executable: libreOfficeExecutable!, input: source, inputName: name, filter: 'pdf', outExtension: 'pdf');
        engine = 'LibreOffice';
      } else {
        final model = await _readModel(source, name, from, (e) => engine = e);
        pdf = (await compute(_writeJob, _WriteJob(model, DocFormat.pdf, options))).bytes;
      }
      final pages = await _rasterize(pdf);
      return _imagesOutput(title, pages, engine, notes);
    }

    // Images and scanned PDFs: text recognition, then the normal writers.
    if (from == DocFormat.image || from == DocFormat.pdf) {
      final extra = <String>[];
      final model = await _readModel(source, name, from, (e) => engine = e, extra.add);
      notes.addAll(extra.where((n) => !notes.contains(n)));
      final result = await compute(_writeJob, _WriteJob(model, to, options));
      return ConversionOutput(
        bytes: result.bytes,
        fileName: '$title.${result.extension}',
        mime: result.mime,
        engine: engine,
        notes: [...notes, if (engine.startsWith('OCR') && from == DocFormat.pdf && !notes.contains('ocr')) 'ocr'],
      );
    }

    final result = await compute(_convertJob, _Job(source, name, from, to, options));
    return ConversionOutput(
      bytes: result.bytes,
      fileName: '$title.${result.extension}',
      mime: result.mime,
      engine: engine,
      notes: notes,
    );
  }

  /// Reads a file into the model; images and scanned PDFs go through OCR.
  Future<DocModel> _readModel(Uint8List bytes, String name, DocFormat from, void Function(String engine) onEngine,
      [void Function(String note)? onNote]) async {
    final title = baseName(name);
    if (from == DocFormat.image) {
      final frames = await compute(prepareForOcr, bytes);
      final pages = <String>[];
      for (final f in frames) {
        pages.add(await ocr.recognize(f));
      }
      onEngine('OCR (Tesseract)');
      return _checkOcr(ocrTextToModel(pages, title));
    }
    if (from != DocFormat.pdf) {
      return compute(_readJob, _Job(bytes, name, from, from, const ConvertOptions()));
    }

    // PDF: pages without text are scans; recognise them with OCR.
    final pdf = await compute(_readPdfPages, bytes);
    final empty = pdf.emptyPages;
    if (empty.isEmpty) return assemblePdfPages(pdf.title ?? title, pdf.pages);
    if (empty.length == pdf.pages.length) {
      // Only scans: without OCR there is nothing to convert.
      final pages = <String>[];
      for (final png in await _rasterize(bytes, dpi: 300)) {
        final prepared = await compute(prepareForOcr, png);
        pages.add(await ocr.recognize(prepared.first));
      }
      onEngine('OCR (Tesseract)');
      return _checkOcr(ocrTextToModel(pages, pdf.title ?? title));
    }
    // Some text pages and some scanned ones.
    if (!ocr.available && !(ocr.needsExternalTesseract && await _tesseractFound())) {
      onNote?.call('ocrSkipped');
      return assemblePdfPages(pdf.title ?? title, pdf.pages);
    }
    try {
      final rendered = await _rasterize(bytes, dpi: 300, pages: empty);
      for (final (k, page) in empty.indexed) {
        if (k >= rendered.length) break;
        final prepared = await compute(prepareForOcr, rendered[k]);
        pdf.pages[page] = ocrPageToBlocks(await ocr.recognize(prepared.first));
      }
      onEngine('Built-in + OCR (Tesseract)');
      onNote?.call('ocr');
    } catch (_) {
      // The text pages are still worth converting; the note says why the
      // scanned ones are missing.
      onNote?.call('ocrSkipped');
    }
    return withLocaleNumbersIn(assemblePdfPages(pdf.title ?? title, pdf.pages));
  }

  Future<bool> _tesseractFound() async {
    await ocr.detect();
    return ocr.available;
  }

  DocModel _checkOcr(DocModel m) {
    if (m.plainText.trim().isEmpty) throw Exception('No text was recognised in the image.');
    return m;
  }

  /// Renders every page of a PDF to PNG.
  Future<List<Uint8List>> _rasterize(Uint8List pdf, {double dpi = 150, List<int>? pages}) async {
    final out = <Uint8List>[];
    await for (final page in Printing.raster(pdf, dpi: dpi, pages: pages)) {
      out.add(await page.toPng());
    }
    if (out.isEmpty) throw Exception('The PDF has no pages to render.');
    return out;
  }

  ConversionOutput _imagesOutput(String title, List<Uint8List> pages, String engine, List<String> notes) {
    if (pages.length == 1) {
      return ConversionOutput(bytes: pages.single, fileName: '$title.png', mime: 'image/png', engine: engine, notes: notes);
    }
    final zip = ZipBuilder();
    final digits = pages.length.toString().length;
    for (var i = 0; i < pages.length; i++) {
      zip.addBytes('$title-${(i + 1).toString().padLeft(digits, '0')}.png', pages[i], stored: true);
    }
    return ConversionOutput(
        bytes: zip.build(), fileName: '$title.zip', mime: 'application/zip', engine: engine, notes: notes);
  }

  /// Converts several files into one document.
  Future<ConversionOutput> merge({
    required List<(Uint8List, String, DocFormat)> files,
    required String title,
    required DocFormat to,
  }) async {
    final options = settings.options(_fonts);
    var engine = 'Built-in';
    final models = [
      for (final (bytes, name, from) in files) await _readModel(bytes, name, from, (e) => engine = e),
    ];
    final merged = mergeModels(title, models);
    if (to == DocFormat.image) {
      final pdf = await compute(_writeJob, _WriteJob(merged, DocFormat.pdf, options));
      return _imagesOutput(title, await _rasterize(pdf.bytes), engine, const []);
    }
    final result = await compute(_writeJob, _WriteJob(merged, to, options));
    return ConversionOutput(
      bytes: result.bytes,
      fileName: '$title.${result.extension}',
      mime: result.mime,
      engine: engine,
    );
  }

  /// Reads a file into the document model, for the preview.
  Future<DocModel> read(Uint8List bytes, String name, DocFormat from) => _readModel(bytes, name, from, (_) {});
}

class _WriteJob {
  _WriteJob(this.model, this.to, this.options);
  final DocModel model;
  final DocFormat to;
  final ConvertOptions options;
}

Future<WriteResult> _writeJob(_WriteJob j) => writeDocument(j.model, j.to, j.options);

class _Job {
  _Job(this.bytes, this.name, this.from, this.to, this.options);
  final Uint8List bytes;
  final String name;
  final DocFormat from;
  final DocFormat to;
  final ConvertOptions options;
}

Future<WriteResult> _convertJob(_Job j) => convertBytes(j.bytes, j.name, j.from, j.to, j.options);

DocModel _readJob(_Job j) => readDocument(j.bytes, j.from, baseName(j.name));

PdfPages _readPdfPages(Uint8List bytes) => PdfReader().readPages(bytes);
