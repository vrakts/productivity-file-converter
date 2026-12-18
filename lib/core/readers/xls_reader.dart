/// Reads Excel 97-2003 (.xls, BIFF8) workbooks: sheets, text, numbers,
/// formula results, dates and bold cells. Formatting and charts need
/// LibreOffice.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../doc_model.dart';
import '../util.dart';
import 'cfb.dart';
import 'codepages.dart';
import 'xlsx_reader.dart' show excelDateToString;

class XlsReader {
  DocModel read(Uint8List bytes, String title) {
    final cf = CompoundFile(bytes);
    final wb = cf.stream('Workbook') ?? cf.stream('Book');
    if (wb == null) throw ConversionException('Not an Excel 97-2003 workbook.');
    final sheets = _Biff(wb).read();
    if (sheets.isEmpty) throw legacyError('No sheets could be read from this Excel file.');
    return DocModel(title: title, sections: sheets);
  }
}

class _Record {
  _Record(this.type, this.data);
  final int type;
  final Uint8List data;
}

class _Biff {
  _Biff(this.s) : d = ByteData.sublistView(s);
  final Uint8List s;
  final ByteData d;

  final _sst = <String>[];
  final _bold = <int>{}; // XF indexes with a bold font
  final _date = <int>{}; // XF indexes with a date format
  int _codePage = 1252;
  bool _biff8 = true;

  /// Records starting at [offset], CONTINUE records kept separate.
  Iterable<(int, _Record)> _records(int offset) sync* {
    var o = offset;
    while (o + 4 <= s.length) {
      final type = d.getUint16(o, Endian.little);
      final len = d.getUint16(o + 2, Endian.little);
      if (o + 4 + len > s.length) break;
      yield (o, _Record(type, Uint8List.sublistView(s, o + 4, o + 4 + len)));
      o += 4 + len;
    }
  }

  List<DocSection> read() {
    final sheets = <(String, int)>[];
    final fonts = <bool>[];
    final formats = <int, String>{};
    final xfFormats = <int>[];
    final xfFonts = <int>[];
    List<Uint8List>? sstParts;

    for (final (_, r) in _records(0)) {
      final b = ByteData.sublistView(r.data);
      switch (r.type) {
        case 0x0809: // BOF
          if (r.data.length >= 2) _biff8 = b.getUint16(0, Endian.little) == 0x0600;
        case 0x002F: // FILEPASS
          throw ConversionException('Password protected Excel files are not supported.');
        case 0x0042: // CODEPAGE
          if (r.data.length >= 2) _codePage = b.getUint16(0, Endian.little);
        case 0x0085: // BOUNDSHEET
          if (r.data.length >= 8 && r.data[5] == 0) {
            sheets.add((_shortString(r.data, 6), b.getUint32(0, Endian.little)));
          }
        case 0x0031: // FONT
          if (r.data.length >= 8) fonts.add(b.getUint16(6, Endian.little) >= 700);
        case 0x041E: // FORMAT
          if (r.data.length >= 4) {
            formats[b.getUint16(0, Endian.little)] =
                _biff8 ? _string(r.data, 2, wide: true).$1 : _shortString(r.data, 2);
          }
        case 0x00E0: // XF
          if (r.data.length >= 4) {
            xfFonts.add(b.getUint16(0, Endian.little));
            xfFormats.add(b.getUint16(2, Endian.little));
          }
        case 0x00FC: // SST
          sstParts = [r.data];
        case 0x003C: // CONTINUE
          sstParts?.add(r.data);
        case 0x000A: // EOF of the globals
          if (sstParts != null) _readSst(sstParts);
          sstParts = null;
      }
      if (r.type == 0x000A) break;
      if (r.type != 0x00FC && r.type != 0x003C && sstParts != null) {
        _readSst(sstParts);
        sstParts = null;
      }
    }

    for (var i = 0; i < xfFonts.length; i++) {
      // Font index 4 does not exist in BIFF: later indexes are off by one.
      final f = xfFonts[i] >= 4 ? xfFonts[i] - 1 : xfFonts[i];
      if (f < fonts.length && fonts[f]) _bold.add(i);
      final fmt = xfFormats[i];
      if ((fmt >= 14 && fmt <= 22) || (fmt >= 45 && fmt <= 47) || _looksLikeDate(formats[fmt])) _date.add(i);
    }

    return [
      for (final (name, offset) in sheets)
        DocSection(SectionKind.sheet, [_sheet(offset)], name: name.isEmpty ? 'Sheet' : name),
    ];
  }

  static bool _looksLikeDate(String? code) {
    if (code == null) return false;
    final stripped = code.replaceAll(RegExp(r'"[^"]*"'), '').replaceAll(RegExp(r'\[[^\]]*\]'), '').toLowerCase();
    return RegExp(r'[dmyhs]').hasMatch(stripped) && !stripped.contains('general');
  }

  TableBlock _sheet(int offset) {
    final cells = <int, Map<int, Cell>>{};
    void put(int row, int col, Cell c) => (cells[row] ??= {})[col] = c;
    (int, int, int)? pendingString; // FORMULA whose text follows in STRING

    var first = true;
    for (final (_, r) in _records(offset)) {
      if (first) {
        first = false;
        if (r.type != 0x0809) break;
        continue;
      }
      if (r.type == 0x000A) break; // EOF
      final b = ByteData.sublistView(r.data);
      if (r.data.length < 6 && r.type != 0x0207) continue;
      final row = r.data.length >= 2 ? b.getUint16(0, Endian.little) : 0;
      final col = r.data.length >= 4 ? b.getUint16(2, Endian.little) : 0;
      final xf = r.data.length >= 6 ? b.getUint16(4, Endian.little) : 0;
      switch (r.type) {
        case 0x00FD: // LABELSST
          if (r.data.length >= 10) {
            final i = b.getUint32(6, Endian.little);
            put(row, col, Cell(i < _sst.length ? _sst[i] : '', bold: _bold.contains(xf)));
          }
        case 0x0204: // LABEL
          put(row, col, Cell(_biff8 ? _string(r.data, 6, wide: true).$1 : _byteString(r.data, 6), bold: _bold.contains(xf)));
        case 0x0203: // NUMBER
          if (r.data.length >= 14) put(row, col, _number(b.getFloat64(6, Endian.little), xf));
        case 0x027E: // RK
          if (r.data.length >= 10) put(row, col, _number(_rk(b.getUint32(6, Endian.little)), xf));
        case 0x00BD: // MULRK
          final last = b.getUint16(r.data.length - 2, Endian.little);
          for (var c = col, o = 4; c <= last && o + 6 <= r.data.length - 2; c++, o += 6) {
            put(row, c, _number(_rk(b.getUint32(o + 2, Endian.little)), b.getUint16(o, Endian.little)));
          }
        case 0x0006: // FORMULA: the cached result
          if (r.data.length >= 14) {
            if (b.getUint16(12, Endian.little) == 0xFFFF) {
              switch (r.data[6]) {
                case 0:
                  pendingString = (row, col, xf);
                case 1:
                  put(row, col, Cell(r.data[8] != 0 ? 'TRUE' : 'FALSE', bold: _bold.contains(xf)));
              }
            } else {
              put(row, col, _number(b.getFloat64(6, Endian.little), xf));
            }
          }
        case 0x0207: // STRING (formula text result)
          if (pendingString != null) {
            final (pr, pc, px) = pendingString;
            put(pr, pc, Cell(_biff8 ? _string(r.data, 0, wide: true).$1 : _byteString(r.data, 0), bold: _bold.contains(px)));
            pendingString = null;
          }
        case 0x0205: // BOOLERR
          if (r.data.length >= 8 && r.data[7] == 0) {
            put(row, col, Cell(r.data[6] != 0 ? 'TRUE' : 'FALSE', bold: _bold.contains(xf)));
          }
      }
    }
    if (cells.isEmpty) return TableBlock([]);
    final maxRow = cells.keys.reduce((a, b) => a > b ? a : b);
    final rows = <List<Cell>>[];
    for (var r = 0; r <= maxRow; r++) {
      final rc = cells[r];
      if (rc == null) {
        rows.add([]);
        continue;
      }
      final maxCol = rc.keys.reduce((a, b) => a > b ? a : b);
      rows.add([for (var c = 0; c <= maxCol; c++) rc[c] ?? const Cell('')]);
    }
    return TableBlock(rows, headerRow: rows.length > 1 && rows.first.isNotEmpty && rows.first.any((c) => c.bold));
  }

  Cell _number(double v, int xf) {
    final bold = _bold.contains(xf);
    if (_date.contains(xf)) return Cell(excelDateToString(v), bold: bold);
    return Cell(numText(v), number: v, bold: bold);
  }

  static double _rk(int rk) {
    double v;
    if (rk & 2 != 0) {
      v = (rk >> 2).toSigned(30).toDouble();
    } else {
      final b = ByteData(8)..setUint32(4, rk & 0xFFFFFFFC, Endian.little);
      v = b.getFloat64(0, Endian.little);
    }
    return rk & 1 != 0 ? v / 100 : v;
  }

  String _byteString(Uint8List data, int o) {
    if (o + 2 > data.length) return '';
    final n = ByteData.sublistView(data).getUint16(o, Endian.little);
    final end = (o + 2 + n).clamp(0, data.length);
    return data.sublist(o + 2, end).map((c) => decodeCodePage(c, _codePage)).join();
  }

  /// Sheet names: 8-bit length, then (BIFF8) an options byte.
  String _shortString(Uint8List data, int o) {
    if (o >= data.length) return '';
    final n = data[o];
    if (!_biff8) {
      return data.sublist(o + 1, (o + 1 + n).clamp(0, data.length)).map((c) => decodeCodePage(c, _codePage)).join();
    }
    final wide = o + 1 < data.length && data[o + 1] & 1 != 0;
    final start = o + 2;
    if (wide) {
      final b = ByteData.sublistView(data);
      return String.fromCharCodes([
        for (var i = 0; i < n && start + i * 2 + 1 < data.length; i++) b.getUint16(start + i * 2, Endian.little)
      ]);
    }
    return latin1.decode(data.sublist(start, (start + n).clamp(0, data.length)));
  }

  /// A BIFF8 unicode string with a 16-bit length: (text, bytes used).
  (String, int) _string(Uint8List data, int o, {required bool wide}) {
    if (o + 3 > data.length) return ('', 0);
    final b = ByteData.sublistView(data);
    final n = b.getUint16(o, Endian.little);
    final flags = data[o + 2];
    var p = o + 3;
    var runs = 0, ext = 0;
    if (flags & 8 != 0) {
      runs = b.getUint16(p, Endian.little);
      p += 2;
    }
    if (flags & 4 != 0) {
      ext = b.getUint32(p, Endian.little);
      p += 4;
    }
    final high = flags & 1 != 0;
    final chars = <int>[];
    for (var i = 0; i < n && p < data.length; i++) {
      if (high) {
        if (p + 1 >= data.length) break;
        chars.add(b.getUint16(p, Endian.little));
        p += 2;
      } else {
        chars.add(data[p]);
        p += 1;
      }
    }
    return (String.fromCharCodes(chars), p + runs * 4 + ext - o);
  }

  /// The shared string table; strings may run on into CONTINUE records,
  /// where each piece of characters starts with a new options byte.
  void _readSst(List<Uint8List> parts) {
    var part = 0;
    var p = 8;
    int byte() {
      while (part < parts.length && p >= parts[part].length) {
        part++;
        p = 0;
      }
      if (part >= parts.length) throw RangeError('end of SST');
      return parts[part][p++];
    }

    int u16() => byte() | (byte() << 8);
    int u32() => u16() | (u16() << 16);
    final count = parts.isEmpty || parts.first.length < 8 ? 0 : ByteData.sublistView(parts.first).getUint32(4, Endian.little);
    try {
      for (var k = 0; k < count; k++) {
        final n = u16();
        var flags = byte();
        final runs = flags & 8 != 0 ? u16() : 0;
        final ext = flags & 4 != 0 ? u32() : 0;
        final chars = <int>[];
        while (chars.length < n) {
          if (part < parts.length && p >= parts[part].length) {
            // Characters continue in the next record with a fresh flag byte.
            part++;
            p = 0;
            flags = byte();
          }
          chars.add(flags & 1 != 0 ? u16() : byte());
        }
        for (var i = 0; i < runs * 4 + ext; i++) {
          byte();
        }
        _sst.add(String.fromCharCodes(chars));
      }
    } on RangeError {
      // A truncated table keeps the strings read so far.
    }
  }
}
