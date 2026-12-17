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
  // Tesseract for Windows cannot open paths with non-ASCII characters
  // (e.g. a Greek user name in the temp folder): prefer ProgramData.
  var root = Directory.systemTemp.path;
  if (Platform.isWindows && !_isAscii(root)) {
    final programData = Platform.environment['ProgramData'] ?? r'C:\ProgramData';
    if (_isAscii(programData)) root = p.join(programData, 'FileConverter');
  }
  final dir = Directory(p.join(root, 'fileconv_ocr', 'tessdata'));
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

bool _isAscii(String s) => s.codeUnits.every((c) => c < 128);

/// Runs `tesseract stdin stdout`: the image goes through a pipe, so no
/// file path (which may hold characters Tesseract cannot open) is involved.
Future<String> runTesseract(String exe, Uint8List png, String tessdata, String languages) async {
  final process = await Process.start(
    exe,
    ['stdin', 'stdout', '--tessdata-dir', tessdata, '-l', languages, '--oem', '1', '--psm', '4', '-c', 'preserve_interword_spaces=1'],
  );
  final out = process.stdout.transform(utf8.decoder).join(); // Tesseract writes UTF-8.
  final err = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(png);
  await process.stdin.close();
  final code = await process.exitCode.timeout(const Duration(minutes: 3), onTimeout: () {
    process.kill();
    return -1;
  });
  if (code != 0) {
    throw Exception('Tesseract failed: ${(await err).trim().split('\n').last}');
  }
  return out;
}
