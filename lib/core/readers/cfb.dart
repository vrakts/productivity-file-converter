/// Reader for Compound File Binary (OLE2) containers: the format of Office
/// 97-2003 files (.doc, .xls, .ppt).
library;

import 'dart:typed_data';

import '../util.dart';

class CompoundFile {
  CompoundFile(this.bytes) : _data = ByteData.sublistView(bytes) {
    if (bytes.length < 512 || !isOleBytes(bytes)) {
      throw ConversionException('Not an Office 97-2003 file.');
    }
    _sectorSize = 1 << _data.getUint16(0x1E, Endian.little);
    _miniSectorSize = 1 << _data.getUint16(0x20, Endian.little);
    if (_sectorSize != 512 && _sectorSize != 4096) {
      throw ConversionException('Damaged Office 97-2003 file (sector size).');
    }
    _miniCutoff = _data.getUint32(0x38, Endian.little);
    _readFat();
    _readDirectory();
  }

  final Uint8List bytes;
  final ByteData _data;
  late final int _sectorSize;
  late final int _miniSectorSize;
  late final int _miniCutoff;
  final _fat = <int>[];
  final _miniFat = <int>[];
  final _entries = <_Entry>[];
  Uint8List _miniStream = Uint8List(0);

  static const _endOfChain = 0xFFFFFFFE;
  static const _free = 0xFFFFFFFF;

  static bool isOleBytes(Uint8List b) =>
      b.length >= 8 && b[0] == 0xD0 && b[1] == 0xCF && b[2] == 0x11 && b[3] == 0xE0 &&
      b[4] == 0xA1 && b[5] == 0xB1 && b[6] == 0x1A && b[7] == 0xE1;

  int _offset(int sector) => (sector + 1) * _sectorSize;

  int _u32(int offset) => offset + 4 <= bytes.length ? _data.getUint32(offset, Endian.little) : _endOfChain;

  void _readFat() {
    final fatSectors = <int>[];
    for (var i = 0; i < 109; i++) {
      final s = _u32(0x4C + i * 4);
      if (s == _free || s == _endOfChain) break;
      fatSectors.add(s);
    }
    // Further FAT sector numbers live in chained DIFAT sectors.
    var difat = _u32(0x44);
    final perSector = _sectorSize ~/ 4;
    var guard = 0;
    while (difat != _endOfChain && difat != _free && guard++ < 100000) {
      final base = _offset(difat);
      for (var i = 0; i < perSector - 1; i++) {
        final s = _u32(base + i * 4);
        if (s != _free && s != _endOfChain) fatSectors.add(s);
      }
      difat = _u32(base + (perSector - 1) * 4);
    }
    for (final s in fatSectors) {
      final base = _offset(s);
      for (var i = 0; i < perSector; i++) {
        _fat.add(_u32(base + i * 4));
      }
    }
  }

  /// Bytes of a chain of regular sectors.
  Uint8List _chain(int start, [int? size]) {
    final out = BytesBuilder(copy: false);
    var s = start;
    var guard = 0;
    while (s != _endOfChain && s < _fat.length && guard++ < _fat.length + 1) {
      final o = _offset(s);
      if (o >= bytes.length) break;
      out.add(Uint8List.sublistView(bytes, o, (o + _sectorSize).clamp(0, bytes.length)));
      s = _fat[s];
    }
    final all = out.toBytes();
    return size == null || size >= all.length ? all : Uint8List.sublistView(all, 0, size);
  }

  void _readDirectory() {
    final dir = _chain(_u32(0x30));
    final d = ByteData.sublistView(dir);
    for (var o = 0; o + 128 <= dir.length; o += 128) {
      final nameLen = d.getUint16(o + 0x40, Endian.little);
      final type = dir[o + 0x42];
      final units = <int>[
        for (var i = 0; i + 1 < nameLen - 2 && i < 64; i += 2) d.getUint16(o + i, Endian.little)
      ];
      _entries.add(_Entry(String.fromCharCodes(units), type, d.getUint32(o + 0x74, Endian.little),
          d.getUint32(o + 0x78, Endian.little)));
    }
    final root = _entries.where((e) => e.type == 5).firstOrNull;
    if (root != null) {
      _miniStream = _chain(root.start, root.size);
      final miniFatStart = _u32(0x3C);
      if (miniFatStart != _endOfChain) {
        final mf = _chain(miniFatStart);
        final md = ByteData.sublistView(mf);
        for (var i = 0; i + 4 <= mf.length; i += 4) {
          _miniFat.add(md.getUint32(i, Endian.little));
        }
      }
    }
  }

  Iterable<String> get streamNames => _entries.where((e) => e.type == 2).map((e) => e.name);

  /// Contents of the stream named [name] (case-insensitive), or null.
  Uint8List? stream(String name) {
    final e = _entries.where((e) => e.type == 2 && e.name.toLowerCase() == name.toLowerCase()).firstOrNull;
    if (e == null) return null;
    if (e.size < _miniCutoff) {
      final out = BytesBuilder(copy: false);
      var s = e.start;
      var guard = 0;
      while (s != _endOfChain && s < _miniFat.length && guard++ < _miniFat.length + 1) {
        final o = s * _miniSectorSize;
        if (o >= _miniStream.length) break;
        out.add(Uint8List.sublistView(_miniStream, o, (o + _miniSectorSize).clamp(0, _miniStream.length)));
        s = _miniFat[s];
      }
      final all = out.toBytes();
      return e.size >= all.length ? all : Uint8List.sublistView(all, 0, e.size);
    }
    return _chain(e.start, e.size);
  }

  /// Office files protected with a password keep their content encrypted.
  bool get encrypted => streamNames.any((n) => n == 'EncryptionInfo' || n == 'EncryptedPackage');
}

class _Entry {
  _Entry(this.name, this.type, this.start, this.size);
  final String name;
  final int type;
  final int start;
  final int size;
}

/// Thrown by the legacy readers for files they cannot open.
ConversionException legacyError(String what) =>
    ConversionException('$what Install LibreOffice to open it with full fidelity.');
