import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

import 'ocr_platform_stub.dart' if (dart.library.io) 'ocr_platform_io.dart' as platform;

/// Text recognition with Tesseract, on every platform:
///
/// * Android, iOS, Linux, macOS and web: the `tesseract_ocr` plugin
///   (Tesseract4Android, SwiftyTesseract, libtesseract, the tesseract
///   command and Tesseract.js) with the Greek and English models bundled
///   in `assets/tessdata`.
/// * Windows: a local Tesseract installation (`tesseract.exe`), fed with
///   the bundled models so Greek works even without the language pack.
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

  static bool get _windows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Whether this platform needs an external Tesseract program.
  bool get needsExternalTesseract => _windows;

  bool get available => !_windows || cliExecutable != null;

  Future<void> init() => detect();

  Future<void> detect() async {
    if (!_windows) return;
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
    if (_windows) {
      final exe = cliExecutable;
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
    } on PlatformException catch (e) {
      if (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.linux) {
        throw OcrUnavailableException(detail: e.message);
      }
      rethrow;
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
  String toString() {
    final hint = switch (defaultTargetPlatform) {
      TargetPlatform.windows => 'install Tesseract OCR (github.com/UB-Mannheim/tesseract/wiki)',
      TargetPlatform.macOS => 'install Tesseract with "brew install tesseract"',
      TargetPlatform.linux => 'install Tesseract (e.g. "sudo apt install tesseract-ocr")',
      _ => 'Tesseract is not available',
    };
    return 'Text recognition needs Tesseract: $hint.${detail == null ? '' : ' ($detail)'}';
  }
}
