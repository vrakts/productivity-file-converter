import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

class LibreOffice {
  static bool get supportedPlatform =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  static List<String> get _candidates {
    if (Platform.isWindows) {
      final pf = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
      final pf86 = Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
      return [
        p.join(pf, 'LibreOffice', 'program', 'soffice.exe'),
        p.join(pf86, 'LibreOffice', 'program', 'soffice.exe'),
      ];
    }
    if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      return [
        '/Applications/LibreOffice.app/Contents/MacOS/soffice',
        p.join(home, 'Applications/LibreOffice.app/Contents/MacOS/soffice'),
        '/opt/homebrew/bin/soffice',
        '/usr/local/bin/soffice',
      ];
    }
    return [
      '/usr/bin/soffice',
      '/usr/bin/libreoffice',
      '/usr/local/bin/soffice',
      '/usr/lib/libreoffice/program/soffice',
      '/opt/libreoffice/program/soffice',
      '/snap/bin/libreoffice',
      '/var/lib/flatpak/exports/bin/org.libreoffice.LibreOffice',
    ];
  }

  /// Returns the path of the LibreOffice executable, or null.
  static Future<String?> detect([String? customPath]) async {
    if (!supportedPlatform) return null;
    if (customPath != null && customPath.trim().isNotEmpty) {
      return File(customPath.trim()).existsSync() ? customPath.trim() : null;
    }
    for (final c in _candidates) {
      if (File(c).existsSync()) return c;
    }
    try {
      final r = await Process.run(Platform.isWindows ? 'where' : 'which',
          [Platform.isWindows ? 'soffice.exe' : 'soffice']);
      if (r.exitCode == 0) {
        final path = (r.stdout as String).split(RegExp(r'[\r\n]+')).first.trim();
        if (path.isNotEmpty) return path;
      }
    } catch (_) {}
    return null;
  }

  /// Converts [input] with `soffice --headless --convert-to`.
  static Future<Uint8List> convert({
    required String executable,
    required Uint8List input,
    required String inputName,
    required String filter,
    required String outExtension,
  }) async {
    final work = await Directory.systemTemp.createTemp('fileconv_');
    try {
      final safeName = inputName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final inFile = File(p.join(work.path, 'in', safeName));
      await inFile.parent.create(recursive: true);
      await inFile.writeAsBytes(input);
      final outDir = Directory(p.join(work.path, 'out'))..createSync();
      // A private profile avoids clashing with a running LibreOffice.
      final profile = Uri.directory(p.join(work.path, 'profile')).toString();
      final result = await Process.run(executable, [
        '-env:UserInstallation=$profile',
        '--headless',
        '--norestore',
        '--nolockcheck',
        '--convert-to',
        filter,
        '--outdir',
        outDir.path,
        inFile.path,
      ]).timeout(const Duration(minutes: 3));
      final outputs = outDir
          .listSync()
          .whereType<File>()
          .where((f) => p.extension(f.path).toLowerCase() == '.$outExtension')
          .toList();
      if (outputs.isEmpty) {
        final err = '${result.stderr}'.trim();
        throw Exception('LibreOffice could not convert the file'
            '${err.isEmpty ? '' : ': ${err.split('\n').last}'}');
      }
      return await outputs.first.readAsBytes();
    } finally {
      try {
        await work.delete(recursive: true);
      } catch (_) {}
    }
  }
}
