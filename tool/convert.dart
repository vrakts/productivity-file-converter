// Command line front-end for the built-in conversion engine.
//
//   dart run tool/convert.dart <input> <output-format> [output-dir]
//   dart run tool/convert.dart --all <input> <output-dir>   (every format)
//
// Useful for scripting and for testing the engine without the UI.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_converter/core/formats.dart';
import 'package:file_converter/core/pipeline.dart';

Future<void> main(List<String> args) async {
  final all = args.isNotEmpty && args.first == '--all';
  final rest = all ? args.sublist(1) : args;
  if (rest.length < (all ? 2 : 2)) {
    stderr.writeln('usage: convert.dart <input> <format> [outdir] | --all <input> <outdir>');
    exit(64);
  }
  final input = File(rest[0]);
  final bytes = await input.readAsBytes();
  final name = input.uri.pathSegments.last;
  final from = sniffFormat(bytes, name);
  if (from == null) {
    stderr.writeln('Unsupported input: $name');
    exit(65);
  }
  final fonts = _fonts();
  final options = ConvertOptions(pdfFonts: fonts);
  final targets = all
      ? from.targets
      : [DocFormat.values.firstWhere((f) => f.aliases.contains(rest[1].toLowerCase()))];
  final outDir = Directory(all ? rest[1] : (rest.length > 2 ? rest[2] : input.parent.path));
  await outDir.create(recursive: true);
  var failed = 0;
  for (final to in targets) {
    final sw = Stopwatch()..start();
    try {
      final r = await convertBytes(bytes, name, from, to, options);
      final out = File('${outDir.path}/${baseName(name)}.${from.extension}-to.${r.extension}');
      await out.writeAsBytes(r.bytes);
      stdout.writeln('OK   ${from.extension} -> ${to.extension.padRight(4)} ${r.bytes.length.toString().padLeft(8)} B  ${sw.elapsedMilliseconds} ms  ${out.path}');
    } catch (e, st) {
      failed++;
      stdout.writeln('FAIL ${from.extension} -> ${to.extension}: $e');
      stderr.writeln(st);
    }
  }
  exit(failed == 0 ? 0 : 1);
}

PdfFontData? _fonts() {
  // Next to the script (dart run) or in the current folder (compiled).
  final dir = [
    '${File(Platform.script.toFilePath()).parent.parent.path}/assets/fonts',
    '${Directory.current.path}/assets/fonts',
  ].firstWhere((d) => File('$d/LiberationSans-Regular.ttf').existsSync(), orElse: () => '');
  if (dir.isEmpty) {
    stderr.writeln('Warning: assets/fonts not found; PDF output will only show Latin-1 text.');
    return null;
  }
  ByteData byteDataOf(File file) => file.readAsBytesSync().buffer.asByteData();
  PdfFontData family(String name, [Map<String, PdfFontData> families = const {}]) {
    File f(String n) => File('$dir/$name-$n.ttf');
    return PdfFontData(
      regular: byteDataOf(f('Regular')),
      bold: byteDataOf(f('Bold')),
      italic: byteDataOf(f('Italic')),
      boldItalic: byteDataOf(f('BoldItalic')),
      families: families,
    );
  }

  return family('LiberationSans', {'calibri': family('Carlito'), 'cambria': family('Caladea'), 'times new roman': family('LiberationSerif')});
}
