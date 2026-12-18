import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../doc_model.dart';
import '../util.dart';
import 'codepages.dart';

/// Extracts text from PDF files (pure Dart, best effort).
///
/// Handles compressed streams, object streams, ToUnicode maps, simple font
/// encodings and form XObjects. Paragraphs and headings are rebuilt from the
/// position and size of the text. Scanned PDFs (images only) contain no text
/// and need OCR, which is out of scope.
/// The text of a PDF, page by page. Pages without text (scans) are empty;
/// the app can fill them in with OCR before [assemblePdfPages].
class PdfPages {
  PdfPages(this.title, this.pages);
  final String? title;
  final List<List<DocBlock>> pages;

  List<int> get emptyPages => [
        for (final (i, p) in pages.indexed)
          if (p.isEmpty) i
      ];
}

/// Joins pages into one model. A table that runs on from one page to the
/// next becomes one table (with a repeated header row dropped), so a long
/// spreadsheet printed to PDF converts back into a single sheet.
DocModel assemblePdfPages(String title, List<List<DocBlock>> pages) {
  final blocks = <DocBlock>[];
  for (final (i, page) in pages.indexed) {
    if (i > 0) {
      final prev = blocks.lastIndexWhere((b) => b is! PageBreakBlock);
      final first = page.isEmpty ? null : page.first;
      if (prev >= 0 && blocks[prev] is TableBlock && first is TableBlock && prev == blocks.length - 1) {
        final merged = _joinTables(blocks[prev] as TableBlock, first);
        if (merged != null) {
          blocks[prev] = merged;
          blocks.addAll(page.skip(1));
          continue;
        }
      }
      blocks.add(const PageBreakBlock());
    }
    blocks.addAll(page);
  }
  return DocModel(title: title, sections: [DocSection(SectionKind.page, blocks)]);
}

/// Column positions of tables found by position, to align continuations.
final _tableBands = Expando<List<List<double>>>();

TableBlock? _joinTables(TableBlock a, TableBlock b) {
  final ba = _tableBands[a];
  final bb = _tableBands[b];
  List<List<Cell>> rowsA = a.paddedRows;
  List<List<Cell>> rowsB = b.paddedRows;
  List<List<double>>? bands;
  if (ba != null && bb != null) {
    // Union of both tables' columns; each column must land in its own.
    final all = [...ba, ...bb].map((e) => [e[0], e[1]]).toList()..sort((p, q) => p[0].compareTo(q[0]));
    final union = <List<double>>[];
    for (final s in all) {
      // Overlapping columns are one; columns that only touch are not.
      if (union.isNotEmpty && s[0] < union.last[1] - 1) {
        if (s[1] > union.last[1]) union.last[1] = s[1];
      } else {
        union.add(s);
      }
    }
    List<int>? mapCols(List<List<double>> cols) {
      final m = [
        for (final c in cols)
          union.indexWhere((u) => math.min(c[1], u[1]) - math.max(c[0], u[0]) > 1)
      ];
      return m.toSet().length == m.length && !m.contains(-1) ? m : null;
    }

    final ma = mapCols(ba);
    final mb = mapCols(bb);
    if (ma == null || mb == null) return null;
    List<List<Cell>> widen(List<List<Cell>> rows, List<int> map) => [
          for (final r in rows)
            () {
              final out = List<Cell>.filled(union.length, const Cell(''));
              for (var c = 0; c < r.length && c < map.length; c++) {
                out[map[c]] = r[c];
              }
              return out;
            }()
        ];
    rowsA = widen(rowsA, ma);
    rowsB = widen(rowsB, mb);
    bands = union;
  } else if (a.columnCount != b.columnCount) {
    return null;
  }
  // The header repeated at the top of the next page.
  if (rowsB.isNotEmpty && rowsA.isNotEmpty &&
      rowsB.first.map((c) => c.text).join('\u0000') == rowsA.first.map((c) => c.text).join('\u0000')) {
    rowsB = rowsB.sublist(1);
  }
  final joined = TableBlock([...rowsA, ...rowsB], headerRow: a.headerRow);
  if (bands != null) _tableBands[joined] = bands;
  return joined;
}

/// Extracts text from PDF files (pure Dart, best effort).
///
/// Handles compressed streams, object streams, ToUnicode maps, simple font
/// encodings and form XObjects. Paragraphs, headings, lists and tables are
/// rebuilt from the position and size of the text. Scanned pages (images
/// only) have no text: see [PdfPages.emptyPages].
class PdfReader {
  DocModel read(Uint8List bytes, String title) {
    final pages = readPages(bytes);
    if (pages.pages.every((p) => p.isEmpty)) throw ScannedPdfException();
    return assemblePdfPages(pages.title ?? title, pages.pages);
  }

  PdfPages readPages(Uint8List bytes) {
    final pdf = _Pdf(bytes);
    if (pdf.encrypted) {
      throw ConversionException('Encrypted PDF files are not supported.');
    }
    final pages = pdf.pages();
    if (pages.isEmpty) throw ConversionException('No pages found in the PDF.');
    final allLines = <List<_Line>>[];
    final allRules = <List<List<double>>>[];
    for (final page in pages) {
      final text = _PageText(pdf, page);
      allLines.add(text.extract());
      allRules.add(text.rules);
    }
    _dropRunningHeaders(allLines, allRules);
    // Body font size = most common size, weighted by text length.
    final sizes = <int, int>{};
    for (final l in allLines.expand((x) => x)) {
      final k = l.size.round();
      sizes[k] = (sizes[k] ?? 0) + l.text.length;
    }
    final body = sizes.isEmpty
        ? 12.0
        : sizes.entries.reduce((a, b) => a.value >= b.value ? a : b).key.toDouble();
    return PdfPages(pdf.title, [
      for (final (i, lines) in allLines.indexed) _paragraphs(lines, body, allRules[i])
    ]);
  }

  /// Removes headers and footers repeated on most pages (a sheet name, a
  /// company line): the two top-most and bottom-most lines of each page
  /// whose exact text recurs. Page numbers are dropped separately.
  static void _dropRunningHeaders(List<List<_Line>> pages, [List<List<List<double>>>? rules]) {
    if (pages.where((p) => p.isNotEmpty).length < 2) return;

    // Visual rows: line pieces at the same height (a table drawn cell by
    // cell splits one row into many pieces), top and bottom two per page.
    List<List<_Line>> edgeRows(List<_Line> p) {
      final rows = <List<_Line>>[];
      for (final l in [...p]..sort((a, b) => b.y.compareTo(a.y))) {
        if (rows.isNotEmpty && (rows.last.first.y - l.y).abs() < 1) {
          rows.last.add(l);
        } else {
          rows.add([l]);
        }
      }
      return {...rows.take(2), ...rows.reversed.take(2)}.toList();
    }

    String key(List<_Line> row) {
      final segs = row.expand((l) => l.segs).toList()..sort((a, b) => a.x0.compareTo(b.x0));
      return segs.map((s) => s.text).join(' ').trim();
    }

    bool tableRow(List<_Line> row, int page) {
      // Inside a ruled table (a header repeated on every page).
      final y = row.first.y;
      if (rules != null &&
          rules[page].where((r) => r[0] == r[2] && r[1] <= y && r[3] >= y).length >= 2) {
        return true;
      }
      final segs = row.expand((l) => l.segs).toList()..sort((a, b) => a.x0.compareTo(b.x0));
      final size = row.first.size;
      var gaps = 0;
      for (var k = 1; k < segs.length; k++) {
        if (segs[k].x0 - segs[k - 1].x1 > size * 0.6) gaps++;
      }
      return gaps >= 3;
    }

    // Same short text at the same height on several pages.
    final counts = <String, int>{};
    final heights = <String, double>{};
    for (final (pi, p) in pages.indexed) {
      for (final row in edgeRows(p)) {
        final k = key(row);
        if (k.isEmpty || k.length > 80 || tableRow(row, pi)) continue;
        final y = heights[k];
        if (y != null && (y - row.first.y).abs() > row.first.size * 0.5) continue;
        heights[k] = row.first.y;
        counts[k] = (counts[k] ?? 0) + 1;
      }
    }
    final pagesWithText = pages.where((p) => p.isNotEmpty).length;
    final repeated = {
      for (final e in counts.entries)
        if (e.value >= 2 && e.value >= pagesWithText * 0.5) e.key
    };
    if (repeated.isEmpty) return;
    for (final (pi, p) in pages.indexed) {
      final drop = <_Line>{};
      for (final row in edgeRows(p)) {
        final k = key(row);
        if (repeated.contains(k) && !tableRow(row, pi) && (heights[k]! - row.first.y).abs() <= row.first.size * 0.5) {
          drop.addAll(row);
        }
      }
      p.removeWhere(drop.contains);
    }
  }


  static final _pageNumber = RegExp(
      r'^((page|σελίδα|σελ\.)\s*)?\d{1,4}(\s*(/|of|από|-)\s*\d{1,4})?$',
      caseSensitive: false);

  static final _marker = RegExp(r'^([•▪◦●■\-–*]|\d{1,3}[.)]|[a-zA-Zα-ω][.)])$');

  /// A line with at least one gap wider than a generous word space looks
  /// like a table row (cells are padded apart).
  static bool _gappy(_Line l) {
    // The gap after a bullet or list number does not count.
    final start = l.segs.length > 1 && _marker.hasMatch(l.segs.first.text) ? 2 : 1;
    for (var k = start; k < l.segs.length; k++) {
      if (l.segs[k].x0 - l.segs[k - 1].x1 > l.size * 0.6) return true;
    }
    return false;
  }

  /// Finds tables: closely spaced rows whose words line up in two or more
  /// aligned columns. Returns, per first line index, the table and the index
  /// after its last line.
  Map<int, ({TableBlock block, int end})> _findTables(List<_Line> lines) {
    final out = <int, ({TableBlock block, int end})>{};
    var i = 0;
    while (i < lines.length) {
      if (!_gappy(lines[i])) {
        i++;
        continue;
      }
      // Extend over gappy rows and single cells between them.
      var j = i + 1;
      while (j < lines.length) {
        final gap = (lines[j - 1].y - lines[j].y).abs();
        final size = math.max(lines[j].size, lines[j - 1].size);
        if (gap > size * 3.6 || gap < size * 0.5) break;
        if (!_gappy(lines[j]) && lines[j].segs.length > 2) break;
        j++;
      }
      while (j > i + 1 && !_gappy(lines[j - 1])) {
        j--;
      }
      final table = j - i >= 2 ? _tableIn(lines.sublist(i, j)) : null;
      if (table != null) {
        out[i] = (block: table, end: j);
        i = j;
      } else {
        i++;
      }
    }
    return out;
  }

  /// Whether cell extents share a left edge, right edge or centre, allowing
  /// a few exceptions (a header, a wider total).
  static bool _aligned(List<(double, double)> cells, double size) {
    if (cells.length < 3) return true;
    final allowed = math.max(1, cells.length ~/ 10);
    bool by(double Function((double, double)) f) {
      final v = cells.map(f).toList()..sort();
      final mid = v[v.length ~/ 2];
      return v.where((x) => (x - mid).abs() > size * 0.35).length <= allowed;
    }

    return by((e) => e.$1) || by((e) => e.$2) || by((e) => (e.$1 + e.$2) / 2);
  }

  TableBlock? _tableIn(List<_Line> rows) {
    final sizes = rows.map((l) => l.size).toList()..sort();
    final size = sizes[sizes.length ~/ 2];
    if (rows.any((l) => (l.size - size).abs() > size * 0.25)) return null;

    // Column bands: the union of overlapping word extents.
    final spans = [
      for (final l in rows)
        for (final s in l.segs) [s.x0, s.x1]
    ]..sort((p, q) => p[0].compareTo(q[0]));
    var bands = <List<double>>[];
    for (final s in spans) {
      if (bands.isNotEmpty && s[0] <= bands.last[1] + size * 0.15) {
        if (s[1] > bands.last[1]) bands.last[1] = s[1];
      } else {
        bands.add([s[0], s[1]]);
      }
    }

    int bandOf(_Seg s, List<List<double>> bs) {
      var best = 0;
      var bestOverlap = double.negativeInfinity;
      for (var c = 0; c < bs.length; c++) {
        final overlap = math.min(s.x1, bs[c][1]) - math.max(s.x0, bs[c][0]);
        if (overlap > bestOverlap) {
          bestOverlap = overlap;
          best = c;
        }
      }
      return best;
    }

    List<List<List<_Seg>>> place(List<List<double>> bs) => [
          for (final l in rows)
            () {
              final cells = List.generate(bs.length, (_) => <_Seg>[]);
              for (final s in l.segs) {
                cells[bandOf(s, bs)].add(s);
              }
              return cells;
            }()
        ];

    // Merge neighbouring bands that are one column: only word spaces
    // between them, or one of them holds a single cell (a header over
    // numbers aligned differently).
    var merged = true;
    while (merged && bands.length > 1) {
      merged = false;
      final grid = place(bands);
      for (var c = 0; c + 1 < bands.length; c++) {
        final both = grid.where((r) => r[c].isNotEmpty && r[c + 1].isNotEmpty).toList();
        final countA = grid.where((r) => r[c].isNotEmpty).length;
        final countB = grid.where((r) => r[c + 1].isNotEmpty).length;
        // Words a space apart are one cell when the pair nearly always
        // occurs together ("Item 12") or the joined column still lines up
        // ("Orange juice" under "Tea"). A sparse neighbour that would break
        // the alignment (a note next to right-aligned prices) is a column.
        final wordSpaced = both.isNotEmpty &&
            both.every((r) => r[c + 1].first.x0 - r[c].last.x1 <= size * 0.4) &&
            (both.length >= 0.6 * math.max(countA, countB) ||
                _aligned([
                  for (final r in grid)
                    if (r[c].isNotEmpty || r[c + 1].isNotEmpty)
                      ((r[c].isNotEmpty ? r[c] : r[c + 1]).first.x0, (r[c + 1].isNotEmpty ? r[c + 1] : r[c]).last.x1)
                ], size));
        final headerOnly = both.isEmpty && (countA <= 1 || countB <= 1);
        if (wordSpaced || headerOnly) {
          bands = [
            ...bands.sublist(0, c),
            [bands[c][0], math.max(bands[c][1], bands[c + 1][1])],
            ...bands.sublist(c + 2),
          ];
          merged = true;
          break;
        }
      }
    }
    if (bands.length < 2 || bands.length > 40) return null;

    final grid = place(bands);
    if (grid.where((r) => r.where((c) => c.isNotEmpty).length >= 2).length < 2) return null;

    // Every column used by several rows must be aligned (left, right or
    // centre), allowing one exception such as a header.
    for (var c = 0; c < bands.length; c++) {
      final cells = [
        for (final r in grid)
          if (r[c].isNotEmpty) (r[c].first.x0, r[c].last.x1)
      ];
      if (cells.length < 3) continue;
      if (!_aligned(cells, size)) return null;
    }

    final text = [
      for (final r in grid) [for (final c in r) c.map((s) => s.text).join(' ')]
    ];
    // Bullets or numbers followed by text are a list, not a table.
    if (bands.length == 2 && text.every((r) => r[0].isEmpty || _marker.hasMatch(r[0].trim()))) return null;

    final typed = [
      for (final r in text) [for (final c in r) Cell.auto(c)]
    ];
    final header = typed.length > 1 &&
        typed.first.every((c) => c.number == null) &&
        typed.skip(1).any((r) => r.any((c) => c.number != null));
    final table = TableBlock(typed, headerRow: header);
    _tableBands[table] = bands;
    return table;
  }

  /// Page blocks: tables outlined by ruling lines first (each cell read
  /// whole, however many lines it wraps to), then the rest of the text.
  List<DocBlock> _paragraphs(List<_Line> lines, double body, [List<List<double>> rules = const []]) {
    final lattice = rules.isEmpty ? const <_Lattice>[] : _latticeTables(lines, rules);
    if (lattice.isEmpty) return _flow(lines, body);
    // Lines and tables in reading order; lines inside a table are consumed.
    final items = <Object>[];
    final placed = <_Lattice>{};
    for (final l in lines) {
      final outside = <_Seg>[];
      for (final sg in l.segs) {
        final t = lattice.where((t) => t.contains(sg, l)).firstOrNull;
        if (t == null) {
          outside.add(sg);
        } else if (placed.add(t)) {
          items.add(t.table);
        }
      }
      if (outside.length == l.segs.length) {
        items.add(l);
      } else if (outside.isNotEmpty) {
        items.add(_Line(l.y, l.size)
          ..segs.addAll(outside)
          ..sb.write(outside.map((x) => x.text).join(' ')));
      }
    }
    final out = <DocBlock>[];
    var chunk = <_Line>[];
    for (final it in items) {
      if (it is _Line) {
        chunk.add(it);
      } else {
        out.addAll(_flow(chunk, body));
        chunk = [];
        out.add(it as TableBlock);
      }
    }
    out.addAll(_flow(chunk, body));
    return out;
  }

  /// Tables drawn with borders or cell boxes: connected horizontal and
  /// vertical rules form a grid, and each word goes to the cell under it.
  List<_Lattice> _latticeTables(List<_Line> lines, List<List<double>> rules) {
    // Merge collinear pieces.
    List<List<double>> merge(List<List<double>> rs, bool horizontal) {
      final key = horizontal ? 1 : 0, a = horizontal ? 0 : 1, b = horizontal ? 2 : 3;
      final sorted = [...rs]..sort((p, q) => p[key] != q[key] ? p[key].compareTo(q[key]) : p[a].compareTo(q[a]));
      final out = <List<double>>[];
      for (final r in sorted) {
        final last = out.isEmpty ? null : out.last;
        if (last != null && (last[key] - r[key]).abs() < 1.5 && r[a] <= last[b] + 2) {
          if (r[b] > last[b]) last[b] = r[b];
        } else {
          out.add(List.of(r));
        }
      }
      return out;
    }

    final hs = merge(rules.where((r) => r[1] == r[3]).toList(), true);
    final vs = merge(rules.where((r) => r[0] == r[2]).toList(), false);
    if (hs.length < 2 || vs.length < 3) return const [];

    // Connected components of crossing rules.
    final parent = List<int>.generate(hs.length + vs.length, (i) => i);
    int find(int i) => parent[i] == i ? i : (parent[i] = find(parent[i]));
    for (var i = 0; i < hs.length; i++) {
      for (var j = 0; j < vs.length; j++) {
        final h = hs[i], v = vs[j];
        if (v[0] >= h[0] - 2 && v[0] <= h[2] + 2 && h[1] >= v[1] - 2 && h[1] <= v[3] + 2) {
          parent[find(i)] = find(hs.length + j);
        }
      }
    }
    final groups = <int, (List<List<double>>, List<List<double>>)>{};
    for (var i = 0; i < hs.length; i++) {
      groups.putIfAbsent(find(i), () => (<List<double>>[], <List<double>>[])).$1.add(hs[i]);
    }
    for (var j = 0; j < vs.length; j++) {
      groups.putIfAbsent(find(hs.length + j), () => (<List<double>>[], <List<double>>[])).$2.add(vs[j]);
    }

    List<double> cluster(Iterable<double> values) {
      final v = values.toList()..sort();
      final out = <double>[];
      for (final x in v) {
        if (out.isEmpty || x - out.last > 1.5) out.add(x);
      }
      return out;
    }

    final tables = <_Lattice>[];
    for (final (gh, gv) in groups.values) {
      final ys = cluster(gh.map((h) => h[1])).reversed.toList();
      final xs = cluster(gv.map((v) => v[0]));
      if (ys.length < 2 || xs.length < 3) continue; // a frame, not a table
      final t = _Lattice(xs, ys);
      for (final l in lines) {
        for (final sg in l.segs) {
          if (t.contains(sg, l)) t.add(sg, l);
        }
      }
      if (t.build()) tables.add(t);
    }
    return tables;
  }

  List<DocBlock> _flow(List<_Line> lines, double body) {
    final out = <DocBlock>[];
    final para = StringBuffer();
    double? lastY;
    double lastSize = body;
    var paraHeading = 0;

    void flush() {
      final t = para.toString().trim();
      if (t.isNotEmpty) {
        if (paraHeading > 0) {
          out.add(HeadingBlock(paraHeading, [TextRun(t)]));
        } else {
          final bullet = RegExp(r'^([•▪◦●■]\s*|[\-–*]\s+)(.*)$', dotAll: true).firstMatch(t);
          final number = RegExp(r'^(\d{1,3}[.)])\s+(.*)$', dotAll: true).firstMatch(t);
          if (bullet != null) {
            out.add(ListItemBlock.text(bullet.group(2)!));
          } else if (number != null && t.length < 400) {
            out.add(ListItemBlock.text(number.group(2)!, ordered: true));
          } else {
            out.add(ParagraphBlock.text(t));
          }
        }
      }
      para.clear();
    }

    final visible = [
      for (final l in lines)
        if (l.text.trim().isNotEmpty && !_pageNumber.hasMatch(l.text.trim())) l
    ];
    final tables = _findTables(visible);

    for (var i = 0; i < visible.length; i++) {
      final l = visible[i];
      final table = tables[i];
      if (table != null) {
        flush();
        out.add(table.block);
        i = table.end - 1;
        lastY = visible[i].y;
        lastSize = visible[i].size;
        paraHeading = -1;
        continue;
      }
      final text = l.text.trimRight();
      final level = l.size >= body * 1.6
          ? 1
          : l.size >= body * 1.3
              ? 2
              : l.size >= body * 1.12
                  ? 3
                  : 0;
      final gap = lastY == null ? 0.0 : (lastY - l.y).abs();
      final newPara = lastY == null ||
          gap > (lastSize > l.size ? lastSize : l.size) * 1.65 ||
          level != paraHeading ||
          RegExp(r'^([•▪◦●■]|([\-–*]|\d{1,3}[.)])\s)').hasMatch(text.trimLeft());
      if (newPara) {
        flush();
        paraHeading = level;
        para.write(text.trimLeft());
      } else {
        final cur = para.toString();
        if (cur.endsWith('-') && cur.length > 1 && RegExp(r'\w').hasMatch(cur[cur.length - 2])) {
          para.clear();
          para.write(cur.substring(0, cur.length - 1));
          para.write(text.trimLeft());
        } else {
          para.write(' ');
          para.write(text.trimLeft());
        }
      }
      lastY = l.y;
      lastSize = l.size;
    }
    flush();
    return out;
  }
}

/// The PDF has pages but no text layer (a scan): it needs OCR.
class ScannedPdfException extends ConversionException {
  ScannedPdfException()
      : super('This PDF contains no extractable text (it is probably a scanned image).');
}

// ----------------------------------------------------------------- objects

class _Ref {
  const _Ref(this.n);
  final int n;
}

class _Name {
  const _Name(this.v);
  final String v;
  @override
  String toString() => v;
}

class _Str {
  const _Str(this.bytes);
  final List<int> bytes;
}

class _Op {
  const _Op(this.v);
  final String v;
}

class _Stream {
  _Stream(this.dict, this.raw);
  final Map<String, Object?> dict;
  final List<int> raw;
}

bool _isWs(int c) => c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0;
bool _isDelim(int c) =>
    c == 40 || c == 41 || c == 60 || c == 62 || c == 91 || c == 93 || c == 123 || c == 125 ||
    c == 47 || c == 37;

class _Lexer {
  _Lexer(this.b, [this.pos = 0]);
  final List<int> b;
  int pos;

  void skipWs() {
    while (pos < b.length) {
      final c = b[pos];
      if (_isWs(c)) {
        pos++;
      } else if (c == 37) {
        while (pos < b.length && b[pos] != 10 && b[pos] != 13) {
          pos++;
        }
      } else {
        break;
      }
    }
  }

  bool get atEnd {
    skipWs();
    return pos >= b.length;
  }

  /// Reads one object. Returns `_Op` for bare keywords (content streams).
  Object? next() {
    skipWs();
    if (pos >= b.length) return null;
    final c = b[pos];
    if (c == 47) {
      pos++;
      final start = pos;
      while (pos < b.length && !_isWs(b[pos]) && !_isDelim(b[pos])) {
        pos++;
      }
      var name = latin1.decode(b.sublist(start, pos));
      if (name.contains('#')) {
        name = name.replaceAllMapped(RegExp(r'#([0-9A-Fa-f]{2})'),
            (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)));
      }
      return _Name(name);
    }
    if (c == 40) return _literal();
    if (c == 60) {
      if (pos + 1 < b.length && b[pos + 1] == 60) {
        pos += 2;
        final map = <String, Object?>{};
        while (true) {
          skipWs();
          if (pos >= b.length) break;
          if (b[pos] == 62 && pos + 1 < b.length && b[pos + 1] == 62) {
            pos += 2;
            break;
          }
          final k = next();
          if (k is! _Name) {
            if (k == null) break;
            continue;
          }
          map[k.v] = next();
        }
        return map;
      }
      pos++;
      final hex = StringBuffer();
      while (pos < b.length && b[pos] != 62) {
        if (!_isWs(b[pos])) hex.writeCharCode(b[pos]);
        pos++;
      }
      pos++;
      var h = hex.toString();
      if (h.length.isOdd) h += '0';
      final out = <int>[];
      for (var i = 0; i + 1 < h.length; i += 2) {
        out.add(int.tryParse(h.substring(i, i + 2), radix: 16) ?? 0);
      }
      return _Str(out);
    }
    if (c == 91) {
      pos++;
      final list = <Object?>[];
      while (true) {
        skipWs();
        if (pos >= b.length) break;
        if (b[pos] == 93) {
          pos++;
          break;
        }
        list.add(next());
      }
      return list;
    }
    if (c == 93 || c == 62 || c == 41 || c == 123 || c == 125) {
      pos++;
      return _Op(String.fromCharCode(c));
    }
    // Number, ref, or keyword.
    final start = pos;
    while (pos < b.length && !_isWs(b[pos]) && !_isDelim(b[pos])) {
      pos++;
    }
    final tok = latin1.decode(b.sublist(start, pos));
    final n = num.tryParse(tok);
    if (n != null) {
      // Lookahead for "G R".
      if (n is int) {
        final save = pos;
        final m = RegExp(r'^\s+(\d+)\s+R(?![A-Za-z])').firstMatch(
            latin1.decode(b.sublist(pos, (pos + 24).clamp(0, b.length))));
        if (m != null) {
          pos = save + m.end;
          return _Ref(n);
        }
      }
      return n;
    }
    if (tok.startsWith('.') || tok.startsWith('-.')) {
      return num.tryParse(tok.replaceFirst('.', '0.')) ?? 0;
    }
    return switch (tok) {
      'true' => true,
      'false' => false,
      'null' => null,
      _ => _Op(tok),
    };
  }

  _Str _literal() {
    pos++;
    final out = <int>[];
    var depth = 1;
    while (pos < b.length) {
      final c = b[pos++];
      if (c == 92) {
        if (pos >= b.length) break;
        final e = b[pos++];
        switch (e) {
          case 110:
            out.add(10);
          case 114:
            out.add(13);
          case 116:
            out.add(9);
          case 98:
            out.add(8);
          case 102:
            out.add(12);
          case 13:
            if (pos < b.length && b[pos] == 10) pos++;
          case 10:
            break;
          default:
            if (e >= 48 && e <= 55) {
              var v = e - 48;
              for (var k = 0; k < 2 && pos < b.length && b[pos] >= 48 && b[pos] <= 55; k++) {
                v = v * 8 + (b[pos++] - 48);
              }
              out.add(v & 0xFF);
            } else {
              out.add(e);
            }
        }
      } else if (c == 40) {
        depth++;
        out.add(c);
      } else if (c == 41) {
        depth--;
        if (depth == 0) break;
        out.add(c);
      } else {
        out.add(c);
      }
    }
    return _Str(out);
  }
}

class _Pdf {
  _Pdf(this.bytes) {
    _scan();
  }

  final Uint8List bytes;
  final objects = <int, Object?>{};
  bool encrypted = false;
  String? title;
  Map<String, Object?>? _root;

  void _scan() {
    final text = latin1.decode(bytes);
    if (!text.startsWith('%PDF') && !text.substring(0, text.length.clamp(0, 1024)).contains('%PDF')) {
      throw ConversionException('Not a PDF file.');
    }
    final objRe = RegExp(r'(\d+)\s+(\d+)\s+obj\b');
    final streams = <_Stream>[];
    for (final m in objRe.allMatches(text)) {
      final id = int.parse(m.group(1)!);
      final lx = _Lexer(bytes, m.end);
      Object? v;
      try {
        v = lx.next();
      } catch (_) {
        continue;
      }
      if (v is Map<String, Object?>) {
        lx.skipWs();
        if (text.startsWith('stream', lx.pos)) {
          var start = lx.pos + 6;
          if (start < bytes.length && bytes[start] == 13) start++;
          if (start < bytes.length && bytes[start] == 10) start++;
          final len = v['Length'];
          var end = -1;
          if (len is int && start + len <= bytes.length) {
            final after = text.substring(start + len, (start + len + 20).clamp(0, text.length));
            if (after.trimLeft().startsWith('endstream')) end = start + len;
          }
          if (end < 0) {
            end = text.indexOf('endstream', start);
            if (end < 0) end = bytes.length;
            while (end > start && (bytes[end - 1] == 10 || bytes[end - 1] == 13)) {
              end--;
            }
          }
          final s = _Stream(v, Uint8List.sublistView(bytes, start, end));
          objects[id] = s;
          streams.add(s);
          continue;
        }
      }
      objects[id] = v;
    }
    // Object streams.
    for (final s in streams) {
      if (_nameOf(s.dict['Type']) != 'ObjStm') continue;
      final data = decode(s);
      if (data == null) continue;
      final n = _int(s.dict['N']) ?? 0;
      final first = _int(s.dict['First']) ?? 0;
      final hdr = _Lexer(data);
      final pairs = <(int, int)>[];
      for (var k = 0; k < n; k++) {
        final a = hdr.next();
        final o = hdr.next();
        if (a is int && o is int) pairs.add((a, o));
      }
      for (final (id, off) in pairs) {
        if (objects.containsKey(id)) continue;
        try {
          objects[id] = _Lexer(data, first + off).next();
        } catch (_) {}
      }
    }
    // Trailer: last trailer dict or xref stream dict.
    Map<String, Object?>? trailer;
    final tIdx = text.lastIndexOf('trailer');
    if (tIdx >= 0) {
      final t = _Lexer(bytes, tIdx + 7).next();
      if (t is Map<String, Object?>) trailer = t;
    }
    if (trailer == null || trailer['Root'] == null) {
      for (final s in streams.reversed) {
        if (_nameOf(s.dict['Type']) == 'XRef') {
          trailer = s.dict;
          break;
        }
      }
    }
    if (trailer != null) {
      encrypted = trailer['Encrypt'] != null;
      final root = resolve(trailer['Root']);
      if (root is Map<String, Object?>) _root = root;
      final info = resolve(trailer['Info']);
      if (info is Map<String, Object?>) {
        final t = resolve(info['Title']);
        if (t is _Str) {
          final s = decodePdfString(t.bytes).trim();
          if (s.isNotEmpty) title = s;
        }
      }
    }
    _root ??= objects.values
        .whereType<Map<String, Object?>>()
        .where((d) => _nameOf(d['Type']) == 'Catalog')
        .firstOrNull;
  }

  Object? resolve(Object? v, [int depth = 0]) {
    if (v is _Ref && depth < 20) return resolve(objects[v.n], depth + 1);
    return v;
  }

  Map<String, Object?>? dict(Object? v) {
    final r = resolve(v);
    if (r is Map<String, Object?>) return r;
    if (r is _Stream) return r.dict;
    return null;
  }

  List<Map<String, Object?>> pages() {
    final out = <Map<String, Object?>>[];
    final visited = <Object>{};
    void walk(Object? node, Map<String, Object?> inherited) {
      final d = dict(node);
      if (d == null || !visited.add(d)) return;
      final inh = {
        ...inherited,
        if (d['Resources'] != null) 'Resources': d['Resources'],
      };
      final kids = resolve(d['Kids']);
      if (kids is List) {
        for (final k in kids) {
          walk(k, inh);
        }
      } else if (_nameOf(d['Type']) == 'Page' || d['Contents'] != null) {
        out.add({...inh, ...d});
      }
    }

    if (_root != null) walk(_root!['Pages'], const {});
    if (out.isEmpty) {
      // Fallback: every page object in file order.
      for (final o in objects.values) {
        if (o is Map<String, Object?> && _nameOf(o['Type']) == 'Page') out.add(o);
      }
    }
    return out;
  }

  Uint8List? decode(_Stream s) {
    var data = Uint8List.fromList(s.raw);
    final f = resolve(s.dict['Filter']);
    final filters = f is List ? f.map((x) => _nameOf(resolve(x))).toList() : [_nameOf(f)];
    final p = resolve(s.dict['DecodeParms']);
    final parms = p is List ? p.map(dict).toList() : [dict(p)];
    for (var k = 0; k < filters.length; k++) {
      final name = filters[k];
      if (name == null) continue;
      try {
        switch (name) {
          case 'FlateDecode' || 'Fl':
            data = _inflate(data);
            final pr = k < parms.length ? parms[k] : null;
            final predictor = _int(pr?['Predictor']) ?? 1;
            if (predictor >= 10) {
              data = _pngUnpredict(data, _int(pr?['Columns']) ?? 1, _int(pr?['Colors']) ?? 1,
                  _int(pr?['BitsPerComponent']) ?? 8);
            }
          case 'ASCIIHexDecode' || 'AHx':
            data = _asciiHex(data);
          case 'ASCII85Decode' || 'A85':
            data = _ascii85(data);
          default:
            return null; // Images (DCT, JBIG2...) or unsupported.
        }
      } catch (_) {
        return null;
      }
    }
    return data;
  }

  static Uint8List _inflate(Uint8List data) {
    try {
      return ZLibDecoder().decodeBytes(data);
    } catch (_) {
      // Some writers omit the zlib header or checksum.
      return Inflate(data.length > 2 ? data.sublist(2) : data).getBytes();
    }
  }

  static Uint8List _pngUnpredict(Uint8List data, int columns, int colors, int bpc) {
    final bpp = ((colors * bpc) / 8).ceil().clamp(1, 16);
    final rowLen = ((columns * colors * bpc) / 8).ceil();
    final out = BytesBuilder();
    var prev = Uint8List(rowLen);
    for (var i = 0; i + rowLen < data.length + 1 && i < data.length; i += rowLen + 1) {
      final type = data[i];
      final end = (i + 1 + rowLen).clamp(0, data.length);
      final row = Uint8List(rowLen)..setRange(0, end - i - 1, data, i + 1);
      for (var x = 0; x < rowLen; x++) {
        final left = x >= bpp ? row[x - bpp] : 0;
        final up = prev[x];
        final ul = x >= bpp ? prev[x - bpp] : 0;
        row[x] = switch (type) {
          1 => (row[x] + left) & 0xFF,
          2 => (row[x] + up) & 0xFF,
          3 => (row[x] + ((left + up) >> 1)) & 0xFF,
          4 => (row[x] + _paeth(left, up, ul)) & 0xFF,
          _ => row[x],
        };
      }
      out.add(row);
      prev = row;
    }
    return out.toBytes();
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
  }

  static Uint8List _asciiHex(Uint8List d) {
    final s = latin1.decode(d).replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
    final out = <int>[];
    for (var i = 0; i < s.length; i += 2) {
      out.add(int.parse(i + 1 < s.length ? s.substring(i, i + 2) : '${s[i]}0', radix: 16));
    }
    return Uint8List.fromList(out);
  }

  static Uint8List _ascii85(Uint8List d) {
    var s = latin1.decode(d).replaceAll(RegExp(r'\s'), '');
    if (s.startsWith('<~')) s = s.substring(2);
    final end = s.indexOf('~>');
    if (end >= 0) s = s.substring(0, end);
    final out = <int>[];
    var group = <int>[];
    for (final ch in s.codeUnits) {
      if (ch == 122 && group.isEmpty) {
        out.addAll([0, 0, 0, 0]);
        continue;
      }
      group.add(ch - 33);
      if (group.length == 5) {
        var v = 0;
        for (final g in group) {
          v = v * 85 + g;
        }
        out.addAll([(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255]);
        group = [];
      }
    }
    if (group.isNotEmpty) {
      final n = group.length;
      while (group.length < 5) {
        group.add(84);
      }
      var v = 0;
      for (final g in group) {
        v = v * 85 + g;
      }
      final bytes = [(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];
      out.addAll(bytes.take(n - 1));
    }
    return Uint8List.fromList(out);
  }
}

String? _nameOf(Object? v) => v is _Name ? v.v : null;
int? _int(Object? v) => v is num ? v.toInt() : null;
double _num(Object? v) => v is num ? v.toDouble() : 0;

/// Decodes a PDF text string (UTF-16BE with BOM, UTF-8 with BOM, or
/// PDFDocEncoding approximated by cp1252).
String decodePdfString(List<int> b) {
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    final units = <int>[];
    for (var i = 2; i + 1 < b.length; i += 2) {
      units.add((b[i] << 8) | b[i + 1]);
    }
    return String.fromCharCodes(units);
  }
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    return utf8.decode(b.sublist(3), allowMalformed: true);
  }
  return b.map((c) => decodeCodePage(c, 1252)).join();
}

// -------------------------------------------------------------------- fonts

class _Font {
  _Font(_Pdf pdf, Map<String, Object?>? d) {
    if (d == null) return;
    final subtype = _nameOf(d['Subtype']);
    twoByte = subtype == 'Type0';
    final tu = pdf.resolve(d['ToUnicode']);
    if (tu is _Stream) {
      final data = pdf.decode(tu);
      if (data != null) _parseCMap(latin1.decode(data));
    }
    _readWidths(pdf, d);
    final enc = pdf.resolve(d['Encoding']);
    if (!twoByte) {
      String? base;
      if (enc is _Name) base = enc.v;
      final ed = pdf.dict(enc);
      if (ed != null) {
        base = _nameOf(ed['BaseEncoding']);
        final diffs = pdf.resolve(ed['Differences']);
        if (diffs is List) {
          var code = 0;
          for (final x in diffs) {
            if (x is int) {
              code = x;
            } else if (x is _Name) {
              final u = glyphToUnicode(x.v);
              if (u != null) _diff[code] = u;
              code++;
            }
          }
        }
      }
      macRoman = base == 'MacRomanEncoding';
    } else if (enc is _Name && !enc.v.startsWith('Identity')) {
      // A predefined CJK CMap; we cannot map it without data files.
      unknownCMap = toUnicode.isEmpty;
    }
  }

  void _readWidths(_Pdf pdf, Map<String, Object?> d) {
    if (twoByte) {
      final desc = pdf.resolve(d['DescendantFonts']);
      final cid = desc is List && desc.isNotEmpty ? pdf.dict(desc.first) : null;
      if (cid == null) return;
      defaultWidth = _num(pdf.resolve(cid['DW'])) == 0 ? 1000 : _num(pdf.resolve(cid['DW']));
      final w = pdf.resolve(cid['W']);
      if (w is! List) return;
      var i = 0;
      while (i < w.length) {
        final first = pdf.resolve(w[i]);
        if (first is! num) break;
        final next = i + 1 < w.length ? pdf.resolve(w[i + 1]) : null;
        if (next is List) {
          for (var k = 0; k < next.length; k++) {
            _widths[first.toInt() + k] = _num(pdf.resolve(next[k]));
          }
          i += 2;
        } else if (next is num && i + 2 < w.length) {
          final width = _num(pdf.resolve(w[i + 2]));
          for (var c = first.toInt(); c <= next.toInt() && c - first < 65536; c++) {
            _widths[c] = width;
          }
          i += 3;
        } else {
          break;
        }
      }
    } else {
      final firstChar = _int(pdf.resolve(d['FirstChar'])) ?? 0;
      final w = pdf.resolve(d['Widths']);
      if (w is List) {
        for (var k = 0; k < w.length; k++) {
          _widths[firstChar + k] = _num(pdf.resolve(w[k]));
        }
      }
      final fd = pdf.dict(d['FontDescriptor']);
      final mw = _num(pdf.resolve(fd?['MissingWidth']));
      defaultWidth = mw > 0 ? mw : 500;
    }
  }

  final _widths = <int, double>{};
  double defaultWidth = 500;

  int get _len => codeLength ?? (twoByte ? 2 : 1);

  /// Splits [b] into character codes.
  List<int> codes(List<int> b) {
    final out = <int>[];
    final len = _len;
    for (var i = 0; i < b.length; i += len) {
      var code = 0;
      for (var k = 0; k < len && i + k < b.length; k++) {
        code = (code << 8) | b[i + k];
      }
      out.add(code);
    }
    return out;
  }

  /// Glyph width in text space units (1/1000 of the font size).
  double width(int code) => _widths[code] ?? defaultWidth;

  bool twoByte = false;
  bool macRoman = false;
  bool unknownCMap = false;
  int? codeLength;
  final toUnicode = <int, String>{};
  final _diff = <int, String>{};

  void _parseCMap(String s) {
    final cs = RegExp(r'begincodespacerange\s*<([0-9A-Fa-f]+)>').firstMatch(s);
    if (cs != null) codeLength = cs.group(1)!.length ~/ 2;
    for (final block in RegExp(r'beginbfchar(.*?)endbfchar', dotAll: true).allMatches(s)) {
      for (final m in RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]*)>').allMatches(block.group(1)!)) {
        toUnicode[int.parse(m.group(1)!, radix: 16)] = _hexUtf16(m.group(2)!);
        codeLength ??= m.group(1)!.length ~/ 2;
      }
    }
    for (final block in RegExp(r'beginbfrange(.*?)endbfrange', dotAll: true).allMatches(s)) {
      final body = block.group(1)!;
      for (final m in RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(<[0-9A-Fa-f]*>|\[[^\]]*\])')
          .allMatches(body)) {
        final lo = int.parse(m.group(1)!, radix: 16);
        final hi = int.parse(m.group(2)!, radix: 16);
        codeLength ??= m.group(1)!.length ~/ 2;
        final dst = m.group(3)!;
        if (hi - lo > 65535) continue;
        if (dst.startsWith('[')) {
          final items = RegExp(r'<([0-9A-Fa-f]*)>').allMatches(dst).toList();
          for (var k = 0; k <= hi - lo && k < items.length; k++) {
            toUnicode[lo + k] = _hexUtf16(items[k].group(1)!);
          }
        } else {
          final hex = dst.substring(1, dst.length - 1);
          if (hex.isEmpty) continue;
          final base = _hexUtf16(hex);
          final units = base.codeUnits.toList();
          for (var k = 0; k <= hi - lo; k++) {
            final u = List.of(units);
            u[u.length - 1] += k;
            toUnicode[lo + k] = String.fromCharCodes(u);
          }
        }
      }
    }
  }

  static String _hexUtf16(String h) {
    final units = <int>[];
    for (var i = 0; i + 3 < h.length + 1 && i + 4 <= h.length; i += 4) {
      units.add(int.parse(h.substring(i, i + 4), radix: 16));
    }
    if (units.isEmpty && h.length == 2) units.add(int.parse(h, radix: 16));
    return String.fromCharCodes(units);
  }

  String decode(List<int> b) => codes(b).map(char).join();

  String char(int code) {
    final u = toUnicode[code];
    if (u != null) return u;
    if (_len == 1) {
      return _diff[code] ?? (macRoman ? _macRoman(code) : decodeCodePage(code, 1252));
    }
    if (!unknownCMap && code >= 32) return String.fromCharCode(code);
    return '';
  }

  static String _macRoman(int c) {
    if (c < 128) return String.fromCharCode(c);
    const t = 'ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø¿¡¬√ƒ≈∆«»… ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔ\uF8FFÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ';
    return c - 128 < t.length ? t[c - 128] : '?';
  }
}

const _glyphs = {
  'space': ' ', 'exclam': '!', 'quotedbl': '"', 'numbersign': '#', 'dollar': r'$',
  'percent': '%', 'ampersand': '&', 'quotesingle': "'", 'quoteright': '’', 'quoteleft': '‘',
  'parenleft': '(', 'parenright': ')', 'asterisk': '*', 'plus': '+', 'comma': ',',
  'hyphen': '-', 'minus': '−', 'period': '.', 'slash': '/', 'colon': ':', 'semicolon': ';',
  'less': '<', 'equal': '=', 'greater': '>', 'question': '?', 'at': '@', 'bracketleft': '[',
  'backslash': r'\', 'bracketright': ']', 'asciicircum': '^', 'underscore': '_', 'grave': '`',
  'braceleft': '{', 'bar': '|', 'braceright': '}', 'asciitilde': '~', 'bullet': '•',
  'endash': '–', 'emdash': '—', 'quotedblleft': '“', 'quotedblright': '”', 'ellipsis': '…',
  'fi': 'fi', 'fl': 'fl', 'ff': 'ff', 'ffi': 'ffi', 'ffl': 'ffl', 'copyright': '©',
  'registered': '®', 'trademark': '™', 'degree': '°', 'euro': '€', 'section': '§',
  'zero': '0', 'one': '1', 'two': '2', 'three': '3', 'four': '4', 'five': '5', 'six': '6',
  'seven': '7', 'eight': '8', 'nine': '9', 'nbspace': '\u00A0', 'sterling': '£', 'yen': '¥',
  'dagger': '†', 'daggerdbl': '‡', 'guillemotleft': '«', 'guillemotright': '»',
  'quotesinglbase': '‚', 'quotedblbase': '„', 'periodcentered': '·', 'multiply': '×',
  'divide': '÷', 'plusminus': '±', 'eacute': 'é', 'egrave': 'è', 'agrave': 'à', 'ccedilla': 'ç',
  'udieresis': 'ü', 'odieresis': 'ö', 'adieresis': 'ä', 'germandbls': 'ß',
};

String? glyphToUnicode(String name) {
  if (name.length == 1) return name;
  final g = _glyphs[name];
  if (g != null) return g;
  final uni = RegExp(r'^uni([0-9A-Fa-f]{4,})').firstMatch(name);
  if (uni != null) {
    final h = uni.group(1)!;
    return String.fromCharCodes([
      for (var i = 0; i + 4 <= h.length; i += 4) int.parse(h.substring(i, i + 4), radix: 16)
    ]);
  }
  final u = RegExp(r'^u([0-9A-Fa-f]{4,6})$').firstMatch(name);
  if (u != null) return String.fromCharCode(int.parse(u.group(1)!, radix: 16));
  final base = name.split('.').first;
  if (base != name) return glyphToUnicode(base);
  return null;
}

// ------------------------------------------------------------- page text

/// A table found from its grid of rules.
class _Lattice {
  _Lattice(this.xs, this.ys);

  /// Column edges, left to right, and row edges, top to bottom.
  final List<double> xs;
  final List<double> ys;
  final _cells = <(int, int), List<(double, _Seg)>>{};
  late TableBlock table;

  bool contains(_Seg s, _Line l) {
    final cx = (s.x0 + s.x1) / 2, cy = l.y + l.size * 0.3;
    return cx > xs.first + 0.5 && cx < xs.last - 0.5 && cy < ys.first - 0.5 && cy > ys.last + 0.5;
  }

  void add(_Seg s, _Line l) {
    final cx = (s.x0 + s.x1) / 2, cy = l.y + l.size * 0.3;
    var c = 0;
    while (c + 2 < xs.length && cx >= xs[c + 1]) {
      c++;
    }
    var r = 0;
    while (r + 2 < ys.length && cy <= ys[r + 1]) {
      r++;
    }
    _cells.putIfAbsent((r, c), () => []).add((l.y, s));
  }

  /// Builds the table; false when the grid holds too little to be one.
  bool build() {
    if (_cells.isEmpty) return false;
    final rows = ys.length - 1, cols = xs.length - 1;
    final text = List.generate(rows, (_) => List.filled(cols, ''));
    for (final MapEntry(key: (r, c), value: words) in _cells.entries) {
      words.sort((a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.x0.compareTo(b.$2.x0));
      // Lines of the cell, top to bottom.
      final lines = <List<_Seg>>[];
      double? y;
      for (final (wy, w) in words) {
        if (y == null || (y - wy).abs() > 1.5) {
          lines.add([]);
          y = wy;
        }
        lines.last.add(w);
      }
      final inner = xs[c + 1] - xs[c] - 6;
      final sb = StringBuffer();
      for (final (i, line) in lines.indexed) {
        if (i > 0) {
          // A single word filling the line was split mid-word by the
          // writer: join without a space.
          // Only a word that fills the line to within about a letter and
          // goes on in lower case was cut by the writer.
          final prev = lines[i - 1];
          final next = line.first.text;
          var split = false;
          // (A new word would start with a capital; a continuation may be
          // lower case, a digit or punctuation, as in a URL.)
          if (prev.length == 1 && next.isNotEmpty && !RegExp(r'^\p{Lu}', unicode: true).hasMatch(next)) {
            final w = prev.single.x1 - prev.single.x0;
            final letter = w / math.max(1, prev.single.text.length);
            split = w >= inner + 6 - 8 - letter * 0.8 ||
                // Links and compound words break after these characters.
                RegExp(r'[=/?&_:\-]$').hasMatch(prev.single.text);
          }
          if (!split) sb.write(' ');
        }
        sb.write(line.map((w) => w.text).join(' '));
      }
      text[r][c] = sb.toString();
    }
    // Drop rows and columns that stay empty (stray rules).
    final keepCols = [for (var c = 0; c < cols; c++) if (text.any((r) => r[c].isNotEmpty)) c];
    final grid = [
      for (final r in text)
        if (r.any((v) => v.isNotEmpty)) [for (final c in keepCols) r[c]]
    ];
    if (keepCols.length < 2 || grid.isEmpty) return false;
    final typed = [
      for (final r in grid) [for (final v in r) Cell.auto(v)]
    ];
    final header = typed.length > 1 && typed.first.every((c) => c.number == null && c.text.isNotEmpty);
    table = TableBlock(typed, headerRow: header);
    _tableBands[table] = [for (final c in keepCols) [xs[c], xs[c + 1]]];
    return true;
  }
}

/// A run of text on a line with its horizontal extent.
class _Seg {
  _Seg(this.text, this.x0, this.x1);
  String text;
  double x0;
  double x1;
}

class _Line {
  _Line(this.y, this.size);
  final double y;
  double size;
  final sb = StringBuffer();

  /// Pieces separated by a visible gap (wider than a word space): table
  /// cells line up as segments.
  final segs = <_Seg>[];
  String get text => sb.toString();
}

class _PageText {
  _PageText(this.pdf, this.page);
  final _Pdf pdf;
  final Map<String, Object?> page;

  final lines = <_Line>[];

  /// Ruling lines and box edges drawn on the page (table borders, cell
  /// boxes): [x0, y0, x1, y1] in page space, horizontal or vertical.
  final rules = <List<double>>[];
  final _fontCache = <Object, _Font>{};

  double get _pageArea {
    final box = pdf.resolve(page['MediaBox']);
    if (box is List && box.length == 4) {
      return ((_num(pdf.resolve(box[2])) - _num(pdf.resolve(box[0]))) *
              (_num(pdf.resolve(box[3])) - _num(pdf.resolve(box[1]))))
          .abs();
    }
    return 612.0 * 792;
  }

  List<_Line> extract() {
    final contents = pdf.resolve(page['Contents']);
    final parts = <int>[];
    for (final c in contents is List ? contents : [contents]) {
      final s = pdf.resolve(c);
      if (s is _Stream) {
        final d = pdf.decode(s);
        if (d != null) {
          parts.addAll(d);
          parts.add(10);
        }
      }
    }
    _run(Uint8List.fromList(parts), pdf.dict(page['Resources']), _identity, 0);
    return lines;
  }

  static const _identity = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];

  static List<double> _mul(List<double> a, List<double> b) => [
        a[0] * b[0] + a[1] * b[2],
        a[0] * b[1] + a[1] * b[3],
        a[2] * b[0] + a[3] * b[2],
        a[2] * b[1] + a[3] * b[3],
        a[4] * b[0] + a[5] * b[2] + b[4],
        a[4] * b[1] + a[5] * b[3] + b[5],
      ];

  _Font _font(Map<String, Object?>? resources, String name) {
    final fonts = pdf.dict(resources?['Font']);
    final ref = fonts?[name];
    final key = ref is _Ref ? ref.n : (ref ?? name);
    return _fontCache.putIfAbsent(key, () => _Font(pdf, pdf.dict(ref)));
  }

  void _run(Uint8List data, Map<String, Object?>? res, List<double> ctm0, int depth) {
    final lx = _Lexer(data);
    final ops = <Object?>[];
    var ctm = ctm0;
    final stack = <List<double>>[];
    // Current path: straight segments and rectangles, in page space.
    final pathSegs = <List<double>>[];
    final pathRects = <List<double>>[];
    List<double>? cur;
    List<double>? start;
    final pageArea = _pageArea;
    List<double> pt(double x, double y) => [
          x * ctm[0] + y * ctm[2] + ctm[4],
          x * ctm[1] + y * ctm[3] + ctm[5],
        ];
    void addRule(double x0, double y0, double x1, double y1) {
      if ((y0 - y1).abs() < 1.5 && (x1 - x0).abs() > 2) {
        rules.add([math.min(x0, x1), (y0 + y1) / 2, math.max(x0, x1), (y0 + y1) / 2]);
      } else if ((x0 - x1).abs() < 1.5 && (y1 - y0).abs() > 2) {
        rules.add([(x0 + x1) / 2, math.min(y0, y1), (x0 + x1) / 2, math.max(y0, y1)]);
      }
    }

    void commitPath() {
      for (final r in pathRects) {
        final w = r[2] - r[0], h = r[3] - r[1];
        if (w * h > pageArea * 0.9) continue; // a page background, not a border
        if (h < 2.5) {
          addRule(r[0], (r[1] + r[3]) / 2, r[2], (r[1] + r[3]) / 2);
        } else if (w < 2.5) {
          addRule((r[0] + r[2]) / 2, r[1], (r[0] + r[2]) / 2, r[3]);
        } else {
          addRule(r[0], r[1], r[2], r[1]);
          addRule(r[0], r[3], r[2], r[3]);
          addRule(r[0], r[1], r[0], r[3]);
          addRule(r[2], r[1], r[2], r[3]);
        }
      }
      for (final sgm in pathSegs) {
        addRule(sgm[0], sgm[1], sgm[2], sgm[3]);
      }
    }

    void clearPath() {
      pathSegs.clear();
      pathRects.clear();
      cur = null;
      start = null;
    }

    var tm = _identity;
    var tlm = _identity;
    var font = _Font(pdf, null);
    var fontSize = 12.0;
    var leading = 0.0;
    var charSpacing = 0.0;
    var wordSpacing = 0.0;
    var hScale = 1.0;

    /// Shows a string: appends its text and advances the text matrix.
    void show(List<int> bytes) {
      final codes = font.codes(bytes);
      if (codes.isEmpty) return;
      final m = _mul(tm, ctm);
      final x = m[4];
      final y = m[5];
      final scale = math.sqrt(m[2] * m[2] + m[3] * m[3]).clamp(0.01, 1000.0);
      final size = (fontSize * scale).abs();
      final sb = StringBuffer();
      var advance = 0.0;
      // Words with their extent, in text space units along the line.
      final words = <(String, double, double)>[];
      final word = StringBuffer();
      var wordStart = 0.0;
      for (final c in codes) {
        final ch = font.char(c);
        sb.write(ch);
        final w = (font.width(c) / 1000 * fontSize + charSpacing + (ch == ' ' ? wordSpacing : 0)) * hScale;
        if (ch.trim().isEmpty) {
          if (word.isNotEmpty) words.add((word.toString(), wordStart, advance));
          word.clear();
        } else {
          if (word.isEmpty) wordStart = advance;
          word.write(ch);
        }
        advance += w;
      }
      if (word.isNotEmpty) words.add((word.toString(), wordStart, advance));
      tm = _mul([1, 0, 0, 1, advance, 0], tm);
      final end = _mul(tm, ctm);
      _emit(sb.toString(), x, y, size,
          [for (final (t, a, b) in words) _Seg(t, x + m[0] * a, x + m[0] * b)]);
      _lastEndX = end[4];
    }

    void nextLine() {
      tlm = _mul([1, 0, 0, 1, 0, -(leading == 0 ? fontSize * 1.2 : leading)], tlm);
      tm = tlm;
    }

    while (!lx.atEnd) {
      Object? t;
      try {
        t = lx.next();
      } catch (_) {
        break;
      }
      if (t is! _Op) {
        ops.add(t);
        continue;
      }
      switch (t.v) {
        case 'BT':
          tm = _identity;
          tlm = _identity;
        case 'q':
          stack.add(ctm);
        case 'Q':
          if (stack.isNotEmpty) ctm = stack.removeLast();
        case 'cm':
          if (ops.length >= 6) {
            final v = ops.sublist(ops.length - 6).map(_num).toList();
            ctm = _mul(v, ctm);
          }
        case 're':
          if (ops.length >= 4 && rules.length < 20000) {
            final v = ops.sublist(ops.length - 4).map(_num).toList();
            final a = pt(v[0], v[1]), b = pt(v[0] + v[2], v[1] + v[3]);
            pathRects.add([math.min(a[0], b[0]), math.min(a[1], b[1]), math.max(a[0], b[0]), math.max(a[1], b[1])]);
          }
        case 'm':
          if (ops.length >= 2) cur = start = pt(_num(ops[ops.length - 2]), _num(ops.last));
        case 'l':
          if (ops.length >= 2) {
            final p = pt(_num(ops[ops.length - 2]), _num(ops.last));
            if (cur != null) pathSegs.add([cur![0], cur![1], p[0], p[1]]);
            cur = p;
          }
        case 'h':
          if (cur != null && start != null) pathSegs.add([cur![0], cur![1], start![0], start![1]]);
          cur = start;
        case 'S' || 's' || 'f' || 'F' || 'f*' || 'B' || 'B*' || 'b' || 'b*':
          commitPath();
          clearPath();
        case 'n':
          // Clipping paths are not drawn: some writers clip each cell to its
          // text, which says nothing about the row height.
          clearPath();
        case 'Tf':
          if (ops.length >= 2) {
            final n = ops[ops.length - 2];
            if (n is _Name) font = _font(res, n.v);
            fontSize = _num(ops.last);
          }
        case 'TL':
          if (ops.isNotEmpty) leading = _num(ops.last);
        case 'Tc':
          if (ops.isNotEmpty) charSpacing = _num(ops.last);
        case 'Tw':
          if (ops.isNotEmpty) wordSpacing = _num(ops.last);
        case 'Tz':
          if (ops.isNotEmpty) hScale = _num(ops.last) / 100;
        case 'Td' || 'TD':
          if (ops.length >= 2) {
            final tx = _num(ops[ops.length - 2]);
            final ty = _num(ops.last);
            if (t.v == 'TD') leading = -ty;
            tlm = _mul([1, 0, 0, 1, tx, ty], tlm);
            tm = tlm;
          }
        case 'Tm':
          if (ops.length >= 6) {
            tlm = ops.sublist(ops.length - 6).map(_num).toList();
            tm = tlm;
          }
        case 'T*':
          nextLine();
        case 'Tj':
          if (ops.isNotEmpty && ops.last is _Str) show((ops.last as _Str).bytes);
        case "'":
          nextLine();
          if (ops.isNotEmpty && ops.last is _Str) show((ops.last as _Str).bytes);
        case '"':
          if (ops.length >= 3) {
            wordSpacing = _num(ops[ops.length - 3]);
            charSpacing = _num(ops[ops.length - 2]);
          }
          nextLine();
          if (ops.isNotEmpty && ops.last is _Str) show((ops.last as _Str).bytes);
        case 'TJ':
          if (ops.isNotEmpty && ops.last is List) {
            for (final x in ops.last as List) {
              if (x is _Str) {
                show(x.bytes);
              } else if (x is num) {
                tm = _mul([1, 0, 0, 1, -x / 1000 * fontSize * hScale, 0], tm);
              }
            }
          }
        case 'Do':
          if (depth < 5 && ops.isNotEmpty && ops.last is _Name) {
            final xo = pdf.dict(res?['XObject']);
            final s = pdf.resolve(xo?[(ops.last as _Name).v]);
            if (s is _Stream && _nameOf(s.dict['Subtype']) == 'Form') {
              final d = pdf.decode(s);
              if (d != null) {
                final mat = pdf.resolve(s.dict['Matrix']);
                final fm = mat is List && mat.length == 6 ? mat.map(_num).toList() : _identity;
                _run(d, pdf.dict(s.dict['Resources']) ?? res, _mul(fm, ctm), depth + 1);
              }
            }
          }
        case 'BI':
          // Skip inline image data up to "EI".
          final idx = _indexOf(data, const [69, 73], lx.pos);
          lx.pos = idx < 0 ? data.length : idx + 2;
      }
      ops.clear();
    }
  }

  double? _lastEndX;

  void _emit(String text, double x, double y, double size, List<_Seg> words) {
    if (text.isEmpty) return;
    final last = lines.isEmpty ? null : lines.last;
    if (last == null || (last.y - y).abs() > size * 0.5) {
      lines.add(_Line(y, size)
        ..sb.write(text)
        ..segs.addAll(words));
      return;
    }
    final t = last.text;
    final gap = _lastEndX == null ? 0.0 : x - _lastEndX!;
    final needsSpace = t.isNotEmpty &&
        !t.endsWith(' ') &&
        !text.startsWith(' ') &&
        (gap > size * 0.18 || gap < -size * 2);
    if (needsSpace) last.sb.write(' ');
    last.sb.write(text);
    if (size > last.size) last.size = size;
    for (final w in words) {
      final prev = last.segs.isEmpty ? null : last.segs.last;
      // Pieces of one word drawn separately (kerning) join up.
      final g = prev == null ? double.infinity : w.x0 - prev.x1;
      if (prev != null && g > -size * 0.3 && g < size * 0.1) {
        prev
          ..text = '${prev.text}${w.text}'
          ..x1 = w.x1 > prev.x1 ? w.x1 : prev.x1;
      } else {
        last.segs.add(w);
      }
    }
  }

  static int _indexOf(List<int> d, List<int> pat, int from) {
    for (var i = from; i + pat.length <= d.length; i++) {
      if (_isWs(d[i - 1 < 0 ? 0 : i - 1]) && d[i] == pat[0] && d[i + 1] == pat[1] &&
          (i + 2 >= d.length || _isWs(d[i + 2]))) {
        return i;
      }
    }
    return -1;
  }
}
