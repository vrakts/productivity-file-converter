import 'dart:typed_data';

Future<String> writeTemp(Uint8List png) => throw UnsupportedError('No file system on this platform.');

Future<void> deleteTemp(String path) async {}

Future<String?> detectTesseract() async => null;

Future<String> bundledTessdataDir(Future<Uint8List> Function(String name) load) =>
    throw UnsupportedError('Not available on this platform.');

Future<String> runTesseract(String exe, Uint8List png, String tessdata, String languages) =>
    throw UnsupportedError('Not available on this platform.');
