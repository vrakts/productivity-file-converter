import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app/settings.dart';
import '../core/doc_model.dart';
import '../core/formats.dart';
import '../core/pipeline.dart';
import 'libreoffice/libreoffice.dart';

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
  ConverterService(this.settings);

  final SettingsController settings;

  PdfFontData? _fonts;
  String? libreOfficeExecutable;
  bool detecting = false;

  bool get libreOfficeSupported => LibreOffice.supportedPlatform;
  bool get libreOfficeAvailable => libreOfficeExecutable != null;

  Future<void> init() async {
    await Future.wait([_loadFonts(), detectLibreOffice()]);
  }

  Future<void> _loadFonts() async {
    try {
      Future<ByteData> f(String n) => rootBundle.load('assets/fonts/LiberationSans-$n.ttf');
      _fonts = PdfFontData(
        regular: await f('Regular'),
        bold: await f('Bold'),
        italic: await f('Italic'),
        boldItalic: await f('BoldItalic'),
      );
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
    if (legacy) {
      // Old binary formats: LibreOffice turns them into the modern format,
      // then the built-in engine takes over.
      if (!libreOfficeAvailable) {
        throw Exception('LibreOffice is required to read .doc, .xls and .ppt files.');
      }
      source = await LibreOffice.convert(
        executable: libreOfficeExecutable!,
        input: bytes,
        inputName: name,
        filter: loFilter(from, loFamily(from)!),
        outExtension: from.extension,
      );
      engine = 'LibreOffice + Built-in';
    }

    final result = await compute(_convertJob, _Job(source, name, from, to, options));
    return ConversionOutput(
      bytes: result.bytes,
      fileName: '$title.${result.extension}',
      mime: result.mime,
      engine: engine,
      notes: [
        ...conversionCaveats(from, to),
        if (to != DocFormat.txt && to != DocFormat.csv && to != DocFormat.md && from != DocFormat.pdf &&
            from.category != FormatCategory.text)
          'builtinFidelity',
      ],
    );
  }

  /// Converts several files into one document.
  Future<ConversionOutput> merge({
    required List<(Uint8List, String, DocFormat)> files,
    required String title,
    required DocFormat to,
  }) async {
    final options = settings.options(_fonts);
    final result = await compute(_mergeJob, _MergeJob(files, title, to, options));
    return ConversionOutput(
      bytes: result.bytes,
      fileName: '$title.${result.extension}',
      mime: result.mime,
      engine: 'Built-in',
    );
  }

  /// Reads a file into the document model, for the preview.
  Future<DocModel> read(Uint8List bytes, String name, DocFormat from) =>
      compute(_readJob, _Job(bytes, name, from, from, const ConvertOptions()));
}

class _Job {
  _Job(this.bytes, this.name, this.from, this.to, this.options);
  final Uint8List bytes;
  final String name;
  final DocFormat from;
  final DocFormat to;
  final ConvertOptions options;
}

class _MergeJob {
  _MergeJob(this.files, this.title, this.to, this.options);
  final List<(Uint8List, String, DocFormat)> files;
  final String title;
  final DocFormat to;
  final ConvertOptions options;
}

Future<WriteResult> _convertJob(_Job j) => convertBytes(j.bytes, j.name, j.from, j.to, j.options);

Future<WriteResult> _mergeJob(_MergeJob j) => mergeBytes(j.files, j.title, j.to, j.options);

DocModel _readJob(_Job j) => readDocument(j.bytes, j.from, baseName(j.name));
