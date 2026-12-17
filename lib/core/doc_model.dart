/// Format-neutral intermediate representation.
///
/// Every reader turns a file into a [DocModel]; every writer turns a
/// [DocModel] into a file. This makes any-to-any conversion possible with
/// one reader and one writer per format.
library;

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

  factory Cell.auto(String text, {bool bold = false}) {
    final t = text.trim();
    final n = _numberPattern.hasMatch(t) ? num.tryParse(t) : null;
    return Cell(text, number: n, bold: bold);
  }

  static final _numberPattern = RegExp(r'^-?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$');

  final String text;
  final num? number;
  final bool bold;

  bool get isEmpty => text.isEmpty && number == null;
}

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
  DocSection(this.kind, this.blocks, {this.name, this.notes});

  final SectionKind kind;
  final List<DocBlock> blocks;

  /// Sheet name or slide title.
  final String? name;

  /// Speaker notes (slides only).
  final String? notes;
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
