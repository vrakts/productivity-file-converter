import 'dart:typed_data';

class LibreOffice {
  static bool get supportedPlatform => false;

  static Future<String?> detect([String? customPath]) async => null;

  static Future<Uint8List> convert({
    required String executable,
    required Uint8List input,
    required String inputName,
    required String filter,
    required String outExtension,
  }) =>
      throw UnsupportedError('LibreOffice is only available on desktop.');
}
