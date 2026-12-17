import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Thrown when a file cannot be read or written.
class ConversionException implements Exception {
  ConversionException(this.message);
  final String message;
  @override
  String toString() => message;
}

final _invalidXmlChars =
    RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]');

/// Escapes text for XML element content and attribute values.
String xmlEsc(String s) => s
    .replaceAll(_invalidXmlChars, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String htmlEsc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Builds a zip package. Files are added in order; [stored] files are not
/// compressed (needed for the OpenDocument `mimetype` entry).
class ZipBuilder {
  final _archive = Archive();

  void addString(String name, String content, {bool stored = false}) =>
      addBytes(name, utf8.encode(content), stored: stored);

  void addBytes(String name, List<int> bytes, {bool stored = false}) {
    final f = stored
        ? ArchiveFile.noCompress(name, bytes.length, bytes)
        : ArchiveFile.bytes(name, bytes);
    _archive.addFile(f);
  }

  Uint8List build() => ZipEncoder().encodeBytes(_archive);
}

/// Read-only view on a zip package.
class ZipPackage {
  ZipPackage(Uint8List bytes) {
    try {
      _archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw ConversionException(
          'The file is not a valid package (corrupt or password protected).');
    }
  }

  late final Archive _archive;

  bool has(String name) => _archive.findFile(name) != null;

  Uint8List? bytes(String name) => _archive.findFile(name)?.readBytes();

  String? text(String name) {
    final b = bytes(name);
    return b == null ? null : utf8.decode(b, allowMalformed: true);
  }

  XmlDocument? xml(String name) {
    final t = text(name);
    if (t == null) return null;
    try {
      return XmlDocument.parse(t);
    } catch (_) {
      throw ConversionException('Damaged XML part: $name');
    }
  }

  Iterable<String> get names => _archive.files.map((f) => f.name);
}

/// Decodes text bytes, honouring a BOM and falling back to Latin-1.
String decodeText(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _utf16(bytes.sublist(2), little: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _utf16(bytes.sublist(2), little: false);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

String _utf16(Uint8List b, {required bool little}) {
  final units = <int>[];
  for (var i = 0; i + 1 < b.length; i += 2) {
    units.add(little ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1]);
  }
  return String.fromCharCodes(units);
}

/// Local name of an XML element, without namespace prefix.
extension XmlLocal on XmlElement {
  String get local => name.local;

  Iterable<XmlElement> childrenNamed(String local) =>
      childElements.where((e) => e.name.local == local);

  XmlElement? child(String local) {
    for (final e in childElements) {
      if (e.name.local == local) return e;
    }
    return null;
  }

  Iterable<XmlElement> descendantsNamed(String local) =>
      descendantElements.where((e) => e.name.local == local);

  /// The `r:id` relationship attribute (namespaced `id`).
  String? get relId {
    for (final a in attributes) {
      if (a.name.local == 'id' && a.name.prefix != null) return a.value;
    }
    return null;
  }

  /// Attribute by local name, ignoring the namespace prefix.
  String? attr(String local) {
    for (final a in attributes) {
      if (a.name.local == local) return a.value;
    }
    return null;
  }
}

/// Column letters for a zero-based column index (0 -> A, 26 -> AA).
String columnName(int index) {
  var n = index + 1;
  final sb = StringBuffer();
  while (n > 0) {
    final r = (n - 1) % 26;
    sb.write(String.fromCharCode(65 + r));
    n = (n - 1) ~/ 26;
  }
  return sb.toString().split('').reversed.join();
}

/// Zero-based column index from a cell reference such as "BC12".
int columnIndex(String ref) {
  var n = 0;
  for (final c in ref.codeUnits) {
    if (c >= 65 && c <= 90) {
      n = n * 26 + (c - 64);
    } else if (c >= 97 && c <= 122) {
      n = n * 26 + (c - 96);
    } else {
      break;
    }
  }
  return n - 1;
}

/// Number to text without a trailing ".0".
String numText(num n) {
  if (n is int) return n.toString();
  if (n == n.roundToDouble() && n.abs() < 1e15) return n.toInt().toString();
  var s = n.toString();
  if (s.contains('e')) return s;
  // Trim floating point noise such as 0.30000000000000004.
  final p = double.parse(n.toStringAsPrecision(15)).toString();
  return p.endsWith('.0') ? p.substring(0, p.length - 2) : p;
}
