import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/util.dart';
import 'file_output_stub.dart' if (dart.library.io) 'file_output_io.dart' as native;

/// Result of a save: where the file went (a path or a description), or
/// null when the user cancelled.
typedef SaveResult = String?;

class FileOutput {
  static bool get isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  static bool get canShare =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  /// Saves one file: directly into [directory] when given (desktop), else
  /// through the platform save dialog (a download on the web).
  static Future<SaveResult> save(String fileName, Uint8List bytes, String mime, {String? directory}) async {
    if (directory != null && isDesktop) {
      return native.writeUnique(directory, fileName, bytes);
    }
    final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mime);
    if (uri == null) return kIsWeb ? fileName : null;
    return uri.scheme == 'file' ? uri.toFilePath() : fileName;
  }

  /// Saves several files: into a folder on desktop, as one ZIP elsewhere.
  static Future<SaveResult> saveMany(List<(String, Uint8List)> files, {String? directory}) async {
    if (isDesktop) {
      final dir = directory ?? await pickDirectory();
      if (dir == null) return null;
      for (final (name, bytes) in files) {
        await native.writeUnique(dir, name, bytes);
      }
      return dir;
    }
    final zip = ZipBuilder();
    final used = <String>{};
    for (final (name, bytes) in files) {
      var n = name;
      var k = 2;
      while (!used.add(n)) {
        final dot = name.lastIndexOf('.');
        n = dot > 0 ? '${name.substring(0, dot)} ($k)${name.substring(dot)}' : '$name ($k)';
        k++;
      }
      zip.addBytes(n, bytes);
    }
    return save('converted.zip', zip.build(), 'application/zip');
  }

  /// Lets the user pick a folder (desktop). Returns its path.
  static Future<String?> pickDirectory() async {
    final uri = await FilePicker.pickDirectory();
    if (uri == null) return null;
    return uri.scheme == 'file' ? uri.toFilePath() : null;
  }

  static Future<void> share(String fileName, Uint8List bytes, String mime) async {
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, name: fileName, mimeType: mime)],
      fileNameOverrides: [fileName],
    ));
  }
}
