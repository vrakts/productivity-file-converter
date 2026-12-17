import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Writes [bytes] to [dir]/[name], adding " (2)", " (3)"… if the file
/// already exists. Returns the full path.
Future<String> writeUnique(String dir, String name, Uint8List bytes) async {
  final base = p.basenameWithoutExtension(name);
  final ext = p.extension(name);
  var path = p.join(dir, name);
  var k = 2;
  while (await File(path).exists()) {
    path = p.join(dir, '$base ($k)$ext');
    k++;
  }
  await File(path).writeAsBytes(bytes, flush: true);
  return path;
}
