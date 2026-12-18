/// Reads Word 97-2003 (.doc) documents: paragraphs, headings, lists,
/// tables, bold/italic/underline and page breaks. Images, headers,
/// footnotes and exact layout need LibreOffice.
library;

import 'dart:typed_data';

import '../doc_model.dart';
import '../util.dart';
import 'cfb.dart';
import 'codepages.dart';

class DocReader {
  DocModel read(Uint8List bytes, String title) {
    final cf = CompoundFile(bytes);
    if (cf.encrypted) throw ConversionException('This Word document is password-protected.');
    final word = cf.stream('WordDocument');
    if (word == null) throw ConversionException('Not a Word 97-2003 document.');
    final w = ByteData.sublistView(word);
    if (word.length < 0x200 || w.getUint16(0, Endian.little) != 0xA5EC) {
      throw legacyError('This Word file could not be read.');
    }
    final nFib = w.getUint16(2, Endian.little);
    final flags = w.getUint16(0x0A, Endian.little);
    if (flags & 0x0100 != 0) throw ConversionException('This Word document is password-protected.');
    if (nFib < 101 || word.length < 0x1AA) {
      throw legacyError('Word 6/95 files are not supported by the built-in reader.');
    }
    final table = cf.stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
    if (table == null) throw legacyError('This Word file could not be read.');
    final blocks = _Doc(word, table).read();
    return DocModel(title: title, sections: [DocSection(SectionKind.page, blocks)]);
  }
}

class _Para {
  int istd = 0;
  bool inTable = false;
  bool ttp = false;
  int ilfo = 0;
  int ilvl = 0;
  int? outline;
  ParaAlign align = ParaAlign.left;
}

class _Chr {
  bool bold = false;
  bool italic = false;
  bool underline = false;
}

/// FC range [start, end) with properties.
class _Range<T> {
  _Range(this.start, this.end, this.value);
  final int start;
  final int end;
  final T value;
}

T? _lookup<T>(List<_Range<T>> list, int fc) {
  var lo = 0, hi = list.length - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final r = list[mid];
    if (fc < r.start) {
      hi = mid - 1;
    } else if (fc >= r.end) {
      lo = mid + 1;
    } else {
      return r.value;
    }
  }
  return null;
}

class _Doc {
  _Doc(this.word, this.table)
      : w = ByteData.sublistView(word),
        t = ByteData.sublistView(table);
  final Uint8List word;
  final Uint8List table;
  final ByteData w;
  final ByteData t;

  int _w32(int o) => w.getUint32(o, Endian.little);
  int _t16(int o) => o + 2 <= table.length ? t.getUint16(o, Endian.little) : 0;
  int _t32(int o) => o + 4 <= table.length ? t.getUint32(o, Endian.little) : 0;

  /// (fc, lcb) pair [index] of FibRgFcLcb97.
  (int, int) _fcLcb(int index) => (_w32(154 + index * 8), _w32(158 + index * 8));

  List<DocBlock> read() {
    final ccpText = _w32(76);
    final chars = _text(ccpText);
    final papx = _papx();
    final chpx = _chpx();
    final styles = _styles();
    final lists = _lists();

    final blocks = <DocBlock>[];
    var runs = <TextRun>[];
    final cellParts = <String>[];
    var cellBold = true, cellAny = false;
    var row = <Cell>[];
    var rows = <List<Cell>>[];
    final fields = <bool>[]; // true while in a field's instruction part
    var prevMark = 0;

    void flushTable() {
      if (row.isNotEmpty) rows.add(row);
      row = <Cell>[];
      if (rows.isNotEmpty) {
        final header = rows.length > 1 && rows.first.every((c) => c.bold || c.isEmpty);
        blocks.add(TableBlock(rows, headerRow: header));
      }
      rows = <List<Cell>>[];
    }

    void endParagraph(int mark, int fc) {
      final p = _lookup(papx, fc) ?? (_Para()..inTable = mark == 7);
      final r = normalizeRuns(runs);
      runs = <TextRun>[];
      final text = runsText(r);
      if (mark == 7 || p.inTable) {
        // Word marks the end of a row with an extra cell mark (fTtp).
        final rowEnd = mark == 7 && (p.ttp || (papx.isEmpty && prevMark == 7 && cellParts.isEmpty && text.isEmpty));
        if (rowEnd) {
          if (row.isNotEmpty) rows.add(row);
          row = <Cell>[];
          return;
        }
        cellParts.add(text);
        for (final x in r) {
          if (x.text.trim().isEmpty) continue;
          cellAny = true;
          if (!x.bold) cellBold = false;
        }
        if (mark == 7) {
          row.add(Cell.auto(cellParts.join('\n').trim(), bold: cellAny && cellBold));
          cellParts.clear();
          cellBold = true;
          cellAny = false;
        }
        return;
      }
      flushTable();
      if (text.trim().isEmpty) return;
      final sti = styles[p.istd] ?? (p.istd <= 9 ? p.istd : -1);
      final level = sti >= 1 && sti <= 9
          ? sti
          : sti == 62
              ? 0
              : (p.outline != null && p.outline! < 9 ? p.outline! + 1 : null);
      final trimmed = _trimRuns(r);
      if (level != null) {
        blocks.add(HeadingBlock(level > 6 ? 6 : level, trimmed));
      } else if (p.ilfo > 0) {
        blocks.add(ListItemBlock(trimmed,
            level: p.ilvl, ordered: lists(p.ilfo, p.ilvl)));
      } else {
        blocks.add(ParagraphBlock(trimmed, align: p.align));
      }
    }

    _Chr? style;
    final buf = StringBuffer();
    void flushRun() {
      if (buf.isEmpty) return;
      final s = style ?? _Chr();
      runs.add(TextRun(buf.toString(), bold: s.bold, italic: s.italic, underline: s.underline));
      buf.clear();
    }

    for (final (c, fc) in chars) {
      if (c == 0x13) {
        fields.add(true);
        continue;
      }
      if (c == 0x14) {
        if (fields.isNotEmpty) fields[fields.length - 1] = false;
        continue;
      }
      if (c == 0x15) {
        if (fields.isNotEmpty) fields.removeLast();
        continue;
      }
      if (c == 0x0D || c == 0x07 || c == 0x0C) {
        flushRun();
        endParagraph(c == 0x0C ? 0x0D : c, fc);
        prevMark = c;
        if (c == 0x0C) {
          flushTable();
          blocks.add(const PageBreakBlock());
        }
        continue;
      }
      if (fields.contains(true)) continue;
      final String ch;
      switch (c) {
        case 0x01 || 0x02 || 0x03 || 0x04 || 0x05 || 0x08 || 0x1F:
          continue;
        case 0x09:
          ch = '\t';
        case 0x0B:
          ch = '\n';
        case 0x1E:
          ch = '-';
        default:
          if (c < 0x20) continue;
          ch = String.fromCharCode(c);
      }
      final s = _lookup(chpx, fc);
      if (s != style) {
        flushRun();
        style = s;
      }
      buf.write(ch);
      prevMark = 0;
    }
    flushRun();
    if (runs.isNotEmpty) endParagraph(0x0D, -1);
    if (cellParts.isNotEmpty) row.add(Cell.auto(cellParts.join('\n').trim()));
    flushTable();
    while (blocks.isNotEmpty && blocks.last is PageBreakBlock) {
      blocks.removeLast();
    }
    return blocks;
  }

  List<TextRun> _trimRuns(List<TextRun> r) {
    if (r.isEmpty) return r;
    final out = [...r];
    out[0] = out[0].copyWith(text: out[0].text.trimLeft());
    out[out.length - 1] = out.last.copyWith(text: out.last.text.trimRight());
    return normalizeRuns(out);
  }

  /// Main-document characters with their file offsets, from the piece table.
  List<(int, int)> _text(int ccpText) {
    final (fcClx, lcbClx) = _fcLcb(33);
    final out = <(int, int)>[];
    var o = fcClx;
    final end = fcClx + lcbClx;
    while (o < end && o < table.length) {
      final kind = table[o];
      if (kind == 1) {
        o += 3 + _t16(o + 1);
      } else if (kind == 2) {
        final lcb = _t32(o + 1);
        final start = o + 5;
        final n = (lcb - 4) ~/ 12;
        for (var i = 0; i < n && out.length < ccpText; i++) {
          final cpStart = _t32(start + i * 4);
          final cpEnd = _t32(start + (i + 1) * 4);
          final pcd = start + (n + 1) * 4 + i * 8;
          final fcRaw = _t32(pcd + 2);
          final compressed = fcRaw & 0x40000000 != 0;
          final fc = compressed ? (fcRaw & 0x3FFFFFFF) ~/ 2 : fcRaw;
          for (var cp = cpStart; cp < cpEnd && out.length < ccpText; cp++) {
            if (compressed) {
              final at = fc + cp - cpStart;
              if (at >= word.length) break;
              out.add((decodeCodePage(word[at], 1252).codeUnitAt(0), at));
            } else {
              final at = fc + (cp - cpStart) * 2;
              if (at + 2 > word.length) break;
              out.add((w.getUint16(at, Endian.little), at));
            }
          }
        }
        break;
      } else {
        break;
      }
    }
    if (out.isEmpty) throw legacyError('No text could be read from this Word file.');
    return out;
  }

  /// FKP page numbers from a PlcfBte.
  Iterable<int> _pages(int index) sync* {
    final (fc, lcb) = _fcLcb(index);
    if (lcb < 12 || fc + lcb > table.length) return;
    final n = (lcb - 4) ~/ 8;
    for (var i = 0; i < n; i++) {
      yield _t32(fc + (n + 1) * 4 + i * 4) & 0x3FFFFF;
    }
  }

  List<_Range<_Para>> _papx() {
    final out = <_Range<_Para>>[];
    for (final pn in _pages(13)) {
      final base = pn * 512;
      if (base + 512 > word.length) continue;
      final crun = word[base + 511];
      for (var i = 0; i < crun; i++) {
        final start = _w32(base + i * 4), end = _w32(base + (i + 1) * 4);
        final p = _Para();
        final bOffset = word[base + (crun + 1) * 4 + i * 13];
        if (bOffset != 0) {
          var o = base + bOffset * 2;
          int len;
          final cb = word[o];
          if (cb == 0) {
            len = word[o + 1] * 2;
            o += 2;
          } else {
            len = cb * 2 - 1;
            o += 1;
          }
          if (len >= 2 && o + len <= base + 512) {
            p.istd = w.getUint16(o, Endian.little);
            _sprms(o + 2, o + len, (sprm, at) {
              switch (sprm) {
                case 0x2416:
                  p.inTable = word[at] != 0;
                case 0x2417:
                  p.ttp = word[at] != 0;
                case 0x244B: // sprmPFInnerTableCell
                  p.inTable = p.inTable || word[at] != 0;
                case 0x244C: // sprmPFInnerTtp
                  p.ttp = p.ttp || word[at] != 0;
                case 0x460B:
                  p.ilfo = w.getUint16(at, Endian.little);
                case 0x260A:
                  p.ilvl = word[at];
                case 0x2640:
                  p.outline = word[at];
                case 0x2403 || 0x2461:
                  p.align = switch (word[at]) {
                    1 => ParaAlign.center,
                    2 => ParaAlign.right,
                    3 || 4 || 5 => ParaAlign.justify,
                    _ => ParaAlign.left,
                  };
              }
            });
          }
        }
        out.add(_Range(start, end, p));
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  List<_Range<_Chr>> _chpx() {
    final out = <_Range<_Chr>>[];
    for (final pn in _pages(12)) {
      final base = pn * 512;
      if (base + 512 > word.length) continue;
      final crun = word[base + 511];
      for (var i = 0; i < crun; i++) {
        final start = _w32(base + i * 4), end = _w32(base + (i + 1) * 4);
        final off = word[base + (crun + 1) * 4 + i];
        if (off == 0) continue;
        final o = base + off * 2;
        final cb = word[o];
        if (o + 1 + cb > base + 512) continue;
        final c = _Chr();
        _sprms(o + 1, o + 1 + cb, (sprm, at) {
          final v = word[at];
          final on = v == 1 || v == 0x81;
          switch (sprm) {
            case 0x0835:
              c.bold = on;
            case 0x0836:
              c.italic = on;
            case 0x2A3E:
              c.underline = v != 0;
          }
        });
        if (c.bold || c.italic || c.underline) out.add(_Range(start, end, c));
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// Walks the sprms in word[from, to), calling [f] with each operand offset.
  void _sprms(int from, int to, void Function(int sprm, int at) f) {
    var o = from;
    while (o + 2 <= to) {
      final sprm = w.getUint16(o, Endian.little);
      o += 2;
      final int size;
      switch ((sprm >> 13) & 7) {
        case 0 || 1:
          size = 1;
        case 2 || 4 || 5:
          size = 2;
        case 3:
          size = 4;
        case 7:
          size = 3;
        default:
          if (o >= to) return;
          if (sprm == 0xD608 || sprm == 0xD606) {
            if (o + 2 > to) return;
            size = w.getUint16(o, Endian.little) + 1;
          } else {
            size = word[o] + 1;
          }
      }
      if (o + size > to) return;
      f(sprm, o);
      o += size;
    }
  }

  /// istd → sti (built-in style identifier).
  Map<int, int> _styles() {
    final (fc, lcb) = _fcLcb(1);
    final out = <int, int>{};
    if (lcb < 4 || fc + lcb > table.length) return out;
    final cbStshi = _t16(fc);
    final cstd = _t16(fc + 2);
    var o = fc + 2 + cbStshi;
    for (var istd = 0; istd < cstd && o + 2 <= fc + lcb; istd++) {
      final cb = _t16(o);
      if (cb >= 2) out[istd] = _t16(o + 2) & 0x0FFF;
      o += 2 + cb;
    }
    return out;
  }

  /// Returns whether list [ilfo] (1-based) at [ilvl] is numbered.
  bool Function(int, int) _lists() {
    final numbered = <int, List<bool>>{}; // lsid → per level
    final lfo = <int>[]; // ilfo-1 → lsid
    try {
      final (fcLst, lcbLst) = _fcLcb(73);
      if (lcbLst >= 2 && fcLst + lcbLst <= table.length) {
        final cLst = _t16(fcLst);
        final lsids = <(int, bool)>[];
        for (var i = 0; i < cLst; i++) {
          final o = fcLst + 2 + i * 28;
          lsids.add((_t32(o), table[o + 26] & 1 != 0));
        }
        var o = fcLst + 2 + cLst * 28;
        for (final (lsid, simple) in lsids) {
          final levels = <bool>[];
          for (var l = 0; l < (simple ? 1 : 9) && o + 28 <= table.length; l++) {
            final nfc = table[o + 4];
            levels.add(nfc != 23 && nfc != 255);
            final cbChpx = table[o + 24], cbPapx = table[o + 25];
            o += 28 + cbPapx + cbChpx;
            o += 2 + _t16(o) * 2;
          }
          numbered[lsid] = levels;
        }
      }
      final (fcLfo, lcbLfo) = _fcLcb(74);
      if (lcbLfo >= 4 && fcLfo + lcbLfo <= table.length) {
        final n = _t32(fcLfo);
        for (var i = 0; i < n && fcLfo + 4 + i * 16 + 4 <= table.length; i++) {
          lfo.add(_t32(fcLfo + 4 + i * 16));
        }
      }
    } on RangeError {
      // Damaged list tables: lists read as bullets.
    }
    return (ilfo, ilvl) {
      if (ilfo < 1 || ilfo > lfo.length) return false;
      final levels = numbered[lfo[ilfo - 1]];
      if (levels == null || levels.isEmpty) return false;
      return levels[ilvl < levels.length ? ilvl : 0];
    };
  }
}
