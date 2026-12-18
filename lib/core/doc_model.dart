/// Format-neutral intermediate representation.
///
/// Every reader turns a file into a [DocModel]; every writer turns a
/// [DocModel] into a file. This makes any-to-any conversion possible with
/// one reader and one writer per format.
library;

import 'slide_canvas.dart';

export 'slide_canvas.dart';

class TextRun {
  const TextRun(this.text,
      {this.bold = false, this.italic = false, this.underline = false});

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;

  TextRun copyWith({String? text, bool? bold, bool? italic, bool? underline}) =>
      TextRun(text ?? this.text,
          bold: bold ?? this.bold,
          italic: italic ?? this.italic,
          underline: underline ?? this.underline);

  bool sameStyle(TextRun o) =>
      bold == o.bold && italic == o.italic && underline == o.underline;
}

String runsText(List<TextRun> runs) => runs.map((r) => r.text).join();

/// Merges adjacent runs with the same style and drops empty runs.
List<TextRun> normalizeRuns(List<TextRun> runs) {
  final out = <TextRun>[];
  for (final r in runs) {
    if (r.text.isEmpty) continue;
    if (out.isNotEmpty && out.last.sameStyle(r)) {
      out[out.length - 1] = out.last.copyWith(text: out.last.text + r.text);
    } else {
      out.add(r);
    }
  }
  return out;
}

enum ParaAlign { left, center, right, justify }

sealed class DocBlock {
  const DocBlock();
}

class HeadingBlock extends DocBlock {
  HeadingBlock(this.level, this.runs);
  HeadingBlock.text(this.level, String text) : runs = [TextRun(text)];

  /// 1..6. Level 0 is used for a document title.
  final int level;
  final List<TextRun> runs;
  String get text => runsText(runs);
}

class ParagraphBlock extends DocBlock {
  ParagraphBlock(this.runs, {this.align = ParaAlign.left});
  ParagraphBlock.text(String text, {this.align = ParaAlign.left})
      : runs = [TextRun(text)];

  final List<TextRun> runs;
  final ParaAlign align;
  String get text => runsText(runs);
}

class ListItemBlock extends DocBlock {
  ListItemBlock(this.runs, {this.level = 0, this.ordered = false});
  ListItemBlock.text(String text, {this.level = 0, this.ordered = false})
      : runs = [TextRun(text)];

  final List<TextRun> runs;
  final int level;
  final bool ordered;
  String get text => runsText(runs);
}

class Cell {
  const Cell(this.text, {this.number, this.bold = false});

  /// A cell whose text is a plain number also carries it as a number.
  /// Codes that only look numeric stay text: leading zeros ("007"),
  /// exponents ("12E3") and more than 15 digits (beyond what spreadsheets
  /// store exactly).
  factory Cell.auto(String text, {bool bold = false}) {
    final t = text.trim();
    return Cell(text, number: looksNumeric(t) ? num.tryParse(t) : null, bold: bold);
  }

  static final _numberPattern = RegExp(r'^-?(\d+(\.\d+)?|\.\d+)$');

  static bool looksNumeric(String t) {
    if (!_numberPattern.hasMatch(t)) return false;
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length > 15) return false;
    final unsigned = t.startsWith('-') ? t.substring(1) : t;
    // Leading zero before another digit: an identifier, not a quantity.
    if (unsigned.length > 1 && unsigned[0] == '0' && unsigned[1] != '.') return false;
    return true;
  }

  final String text;
  final num? number;
  final bool bold;

  bool get isEmpty => text.isEmpty && number == null;
}

/// Reads numbers written with thousands separators, deciding per table
/// between the Greek/European style (1.234,50) and the English one
/// (1,234.50) from the cells that are unambiguous. Tables read from text
/// (CSV, PDF, Word, web pages…) go through this; real spreadsheets already
/// carry typed numbers.
TableBlock withLocaleNumbers(TableBlock t) {
  final greek = RegExp(r'^-?(\d{1,3}(\.\d{3})+(,\d+)?|\d+,\d+)$');
  final english = RegExp(r'^-?\d{1,3}(,\d{3})+(\.\d+)?$');
  // "1,234" fits both and decides nothing.
  final ambiguous = RegExp(r'^-?\d{1,3},\d{3}$');
  var greekVotes = 0;
  var englishVotes = 0;
  for (final r in t.rows) {
    for (final c in r) {
      final v = c.text.trim();
      if (ambiguous.hasMatch(v)) continue;
      if (greek.hasMatch(v) && !RegExp(r'^-?\d+\.\d+$').hasMatch(v)) greekVotes++;
      if (english.hasMatch(v)) englishVotes++;
    }
  }
  if ((greekVotes == 0) == (englishVotes == 0)) return t;
  final useGreek = greekVotes > 0;
  num? parse(String v) {
    if (v.replaceAll(RegExp(r'[^0-9]'), '').length > 15) return null;
    if (useGreek && (greek.hasMatch(v) || ambiguous.hasMatch(v))) {
      return num.tryParse(v.replaceAll('.', '').replaceAll(',', '.'));
    }
    if (!useGreek && (english.hasMatch(v) || ambiguous.hasMatch(v))) {
      return num.tryParse(v.replaceAll(',', ''));
    }
    return null;
  }

  return TableBlock([
    for (final r in t.rows)
      [
        for (final c in r)
          () {
            final n = parse(c.text.trim());
            return n == null ? c : Cell(c.text, number: n, bold: c.bold);
          }()
      ]
  ], headerRow: t.headerRow);
}

/// Applies [withLocaleNumbers] to every table of a model.
DocModel withLocaleNumbersIn(DocModel m) => DocModel(title: m.title, sections: [
      for (final s in m.sections)
        DocSection(s.kind, [for (final b in s.blocks) b is TableBlock ? withLocaleNumbers(b) : b],
            name: s.name, notes: s.notes, canvas: s.canvas)
    ]);

class TableBlock extends DocBlock {
  TableBlock(this.rows, {this.headerRow = false});

  final List<List<Cell>> rows;
  final bool headerRow;

  int get columnCount =>
      rows.fold(0, (m, r) => r.length > m ? r.length : m);

  /// Rows padded to the same width.
  List<List<Cell>> get paddedRows {
    final w = columnCount;
    return [
      for (final r in rows)
        r.length == w ? r : [...r, for (var i = r.length; i < w; i++) const Cell('')]
    ];
  }
}

class PageBreakBlock extends DocBlock {
  const PageBreakBlock();
}

enum SectionKind { page, sheet, slide }

class DocSection {
  DocSection(this.kind, this.blocks, {this.name, this.notes, this.canvas});

  final SectionKind kind;
  final List<DocBlock> blocks;

  /// Sheet name or slide title.
  final String? name;

  /// Speaker notes (slides only).
  final String? notes;

  /// Exact look of a slide, when the reader knows it (PDF and image output).
  final SlideCanvas? canvas;
}

class DocModel {
  DocModel({required this.title, required this.sections});

  final String title;
  final List<DocSection> sections;

  Iterable<DocBlock> get allBlocks => sections.expand((s) => s.blocks);

  bool get isEmpty => allBlocks.isEmpty;

  /// Plain text of the whole model (used by previews and search).
  String get plainText {
    final b = StringBuffer();
    for (final s in sections) {
      if (s.name != null && s.kind != SectionKind.page) b.writeln(s.name);
      for (final block in s.blocks) {
        switch (block) {
          case HeadingBlock h:
            b.writeln(h.text);
          case ParagraphBlock p:
            b.writeln(p.text);
          case ListItemBlock l:
            b.writeln('${'  ' * l.level}• ${l.text}');
          case TableBlock t:
            for (final r in t.rows) {
              b.writeln(r.map((c) => c.text).join('\t'));
            }
          case PageBreakBlock():
            b.writeln();
        }
      }
      b.writeln();
    }
    return b.toString();
  }
}
