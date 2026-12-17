import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

Future<String> writeTemp(Uint8List png) async {
  final dir = await Directory.systemTemp.createTemp('fileconv_ocr_');
  final file = File(p.join(dir.path, 'page.png'));
  await file.writeAsBytes(png);
  return file.path;
}

Future<void> deleteTemp(String path) async {
  try {
    await File(path).parent.delete(recursive: true);
  } catch (_) {}
}

Future<String?> detectTesseract() async {
  final candidates = <String>[
    if (Platform.isWindows) ...[
      p.join(Platform.environment['ProgramFiles'] ?? r'C:\Program Files', 'Tesseract-OCR', 'tesseract.exe'),
      p.join(Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)', 'Tesseract-OCR', 'tesseract.exe'),
      p.join(Platform.environment['LOCALAPPDATA'] ?? '', 'Programs', 'Tesseract-OCR', 'tesseract.exe'),
    ] else ...[
      '/opt/homebrew/bin/tesseract',
      '/usr/local/bin/tesseract',
      '/usr/bin/tesseract',
      '/opt/local/bin/tesseract',
      '/snap/bin/tesseract',
    ],
  ];
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  try {
    final r = await Process.run(Platform.isWindows ? 'where' : 'which', ['tesseract']);
    if (r.exitCode == 0) {
      final path = (r.stdout as String).split(RegExp(r'[\r\n]+')).first.trim();
      if (path.isNotEmpty) return path;
    }
  } catch (_) {}
  return null;
}

String? _tessdataDir;

/// Copies the bundled models to `<temp>/fileconv_ocr/tessdata` (only when
/// missing or changed) and returns that folder.
Future<String> bundledTessdataDir(Future<Uint8List> Function(String name) load) async {
  if (_tessdataDir != null) return _tessdataDir!;
  final dir = Directory(p.join(Directory.systemTemp.path, 'fileconv_ocr', 'tessdata'));
  await dir.create(recursive: true);
  for (final name in const ['ell.traineddata', 'eng.traineddata']) {
    final bytes = await load(name);
    final file = File(p.join(dir.path, name));
    if (!file.existsSync() || file.lengthSync() != bytes.length) {
      await file.writeAsBytes(bytes, flush: true);
    }
  }
  return _tessdataDir = dir.path;
}

Future<String> runTesseract(String exe, Uint8List png, String tessdata, String languages) async {
  final input = await writeTemp(png);
  try {
    final r = await Process.run(
      exe,
      [input, 'stdout', '--tessdata-dir', tessdata, '-l', languages, '--oem', '1', '--psm', '4', '-c', 'preserve_interword_spaces=1'],
      stdoutEncoding: utf8, // Tesseract always writes UTF-8.
    ).timeout(const Duration(minutes: 3));
    if (r.exitCode != 0) {
      throw Exception('Tesseract failed: ${'${r.stderr}'.trim().split('\n').last}');
    }
    return r.stdout as String;
  } finally {
    await deleteTemp(input);
  }
}
