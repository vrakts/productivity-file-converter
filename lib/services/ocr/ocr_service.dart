import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

import 'ocr_platform_stub.dart' if (dart.library.io) 'ocr_platform_io.dart' as platform;

/// Text recognition with Tesseract, on every platform:
///
/// * Android, iOS and web: the `tesseract_ocr` plugin (Tesseract4Android,
///   SwiftyTesseract and Tesseract.js) with the Greek and English models
///   bundled in `assets/tessdata`.
/// * Windows, macOS and Linux: a local Tesseract installation (the
///   `tesseract` program), fed with the bundled models so Greek works even
///   without the language pack.
class OcrService extends ChangeNotifier {
  /// Models bundled with the app (tessdata_fast).
  static const languages = 'ell+eng';

  static const _options = {
    TesseractConfig.ocrEngineMode: '1', // LSTM only: the fast models have no legacy data.
    TesseractConfig.pageSegMode: PageSegmentationMode.singleColumn,
    TesseractConfig.preserveInterwordSpaces: '1',
  };

  String? cliExecutable;
  bool detecting = false;

  static bool get _desktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// Whether this platform needs an external Tesseract program.
  bool get needsExternalTesseract => _desktop;

  bool get available => !_desktop || cliExecutable != null;

  Future<void> init() => detect();

  Future<void> detect() async {
    if (!_desktop) return;
    detecting = true;
    notifyListeners();
    try {
      cliExecutable = await platform.detectTesseract();
    } catch (_) {
      cliExecutable = null;
    }
    detecting = false;
    notifyListeners();
  }

  /// Recognises the text of one PNG image.
  Future<String> recognize(Uint8List png) async {
    if (_desktop) {
      final exe = cliExecutable ?? await platform.detectTesseract();
      cliExecutable = exe;
      if (exe == null) throw OcrUnavailableException();
      final tessdata = await platform.bundledTessdataDir(_loadAsset);
      return platform.runTesseract(exe, png, tessdata, languages);
    }
    if (kIsWeb) {
      final config = OCRConfig(language: languages, engine: OCREngine.tesseract, options: _options);
      return TesseractOcr.extractText('data:image/png;base64,${base64Encode(png)}', config: config);
    }
    // The plugins take the folder that contains `tessdata/`.
    final tessdata = await platform.bundledTessdataDir(_loadAsset);
    final config = OCRConfig(
      language: languages,
      engine: OCREngine.tesseract,
      tessDataPath: tessdata.substring(0, tessdata.length - '/tessdata'.length),
      options: _options,
    );
    final path = await platform.writeTemp(png);
    try {
      return await TesseractOcr.extractText(path, config: config);
    } finally {
      await platform.deleteTemp(path);
    }
  }

  static Future<Uint8List> _loadAsset(String name) async {
    final data = await rootBundle.load('assets/tessdata/$name');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}

class OcrUnavailableException implements Exception {
  OcrUnavailableException({this.detail});
  final String? detail;

  @override
  String toString() =>
      'Text recognition needs Tesseract: $tesseractInstallHint${detail == null ? '' : ' ($detail)'}';
}

/// How to install Tesseract on this platform.
String get tesseractInstallHint => switch (defaultTargetPlatform) {
      TargetPlatform.windows => 'github.com/UB-Mannheim/tesseract/wiki',
      TargetPlatform.macOS => 'brew install tesseract',
      TargetPlatform.linux => 'sudo apt install tesseract-ocr',
      _ => 'tesseract-ocr.github.io',
    };
