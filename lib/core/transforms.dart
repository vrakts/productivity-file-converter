/// Adapts a [DocModel] to the shape of the target format: a flowing
/// document, a set of sheets or a set of slides.
library;

import 'doc_model.dart';

bool isSheetModel(DocModel m) =>
    m.sections.isNotEmpty && m.sections.every((s) => s.kind == SectionKind.sheet);

bool isSlideModel(DocModel m) =>
    m.sections.isNotEmpty && m.sections.every((s) => s.kind == SectionKind.slide);

/// One flowing list of blocks, for word processors, PDF and text formats.
List<DocBlock> flattenToBlocks(DocModel m) {
  final out = <DocBlock>[];
  for (var i = 0; i < m.sections.length; i++) {
    final s = m.sections[i];
    if (i > 0 && s.kind != SectionKind.page) out.add(const PageBreakBlock());
    if (s.kind != SectionKind.page && (s.name?.isNotEmpty ?? false)) {
      final dup = s.blocks.isNotEmpty &&
          s.blocks.first is HeadingBlock &&
          (s.blocks.first as HeadingBlock).text == s.name;
      if (!dup) out.add(HeadingBlock.text(2, s.name!));
    }
    out.addAll(s.blocks);
    if (s.notes != null && s.notes!.trim().isNotEmpty) {
      out.add(ParagraphBlock([TextRun(s.notes!.trim(), italic: true)]));
    }
  }
  return out;
}

/// A sheet: a name and a table.
class SheetData {
  SheetData(this.name, this.rows, {this.headerHint});
  final String name;
  final List<List<Cell>> rows;

  /// Header row index chosen by the converter; -1 for none.
  final int? headerHint;

  /// Index of the header row, or null. Without an explicit one, a bold
  /// first row followed by data is the header.
  int? get headerRow => headerHint != null
      ? (headerHint! < 0 || headerHint! >= rows.length ? null : headerHint)
      :
      (rows.length > 1 && rows.first.isNotEmpty && rows.first.every((c) => c.bold || c.isEmpty) ? 0 : null);
}

List<SheetData> toSheets(DocModel m) {
  final used = <String>{};
  String unique(String name) {
    var n = sanitizeSheetName(name);
    var base = n;
    var i = 2;
    while (used.contains(n.toLowerCase())) {
      final suffix = ' ($i)';
      base = base.length + suffix.length > 31
          ? base.substring(0, 31 - suffix.length)
          : base;
      n = '$base$suffix';
      i++;
    }
    used.add(n.toLowerCase());
    return n;
  }

  if (isSheetModel(m)) {
    return [
      for (final (i, s) in m.sections.indexed)
        SheetData(
          unique(s.name ?? 'Sheet${i + 1}'),
          [
            for (final b in s.blocks)
              if (b is TableBlock) ...b.rows
          ],
        )
    ];
  }

  final sheets = <SheetData>[];
  final textRows = <List<Cell>>[];
  // Tables with their sheet name and how much text came before them.
  final tables = <(String?, TableBlock, int)>[];
  (String, List<Cell>)? heading;
  for (final s in m.sections) {
    if (s.kind == SectionKind.slide && (s.name?.isNotEmpty ?? false)) {
      textRows.add([Cell(s.name!, bold: true)]);
    }
    for (final b in s.blocks) {
      switch (b) {
        case TableBlock t:
          // A heading right before a table names its sheet (a spreadsheet
          // printed to PDF has each sheet's name above its table).
          String? name = s.kind == SectionKind.sheet ? s.name : null;
          if (name == null && heading != null && textRows.isNotEmpty && identical(textRows.last, heading.$2)) {
            name = heading.$1;
            textRows.removeLast();
          }
          heading = null;
          tables.add((name, t, textRows.length));
        case HeadingBlock h:
          final row = [Cell(h.text, bold: true)];
          textRows.add(row);
          heading = h.text.trim().isEmpty ? null : (h.text.trim(), row);
        case ParagraphBlock p:
          if (p.text.trim().isNotEmpty) textRows.add([Cell.auto(p.text)]);
        case ListItemBlock l:
          textRows.add([Cell('${'  ' * l.level}• ${l.text}')]);
        case PageBreakBlock():
          break;
      }
    }
  }
  // One table with a little text (a title, a note) gives one sheet named
  // after the document: the text goes above and below the table.
  if (tables.length == 1 && textRows.isNotEmpty && textRows.length <= 6) {
    final (name, t, before) = tables.single;
    final above = textRows.sublist(0, before);
    final below = textRows.sublist(before);
    final rows = [
      ...above,
      if (above.isNotEmpty) <Cell>[],
      ...t.rows,
      if (below.isNotEmpty) <Cell>[],
      ...below,
    ];
    final header = t.headerRow ? above.length + (above.isNotEmpty ? 1 : 0) : null;
    return [SheetData(unique(name ?? m.title), rows, headerHint: header ?? -1)];
  }
  for (final (name, t, _) in tables) {
    sheets.add(SheetData(
        unique(name ?? (tables.length == 1 ? m.title : 'Table ${sheets.length + 1}')), t.rows,
        headerHint: t.headerRow ? 0 : -1));
  }
  // Keep the document's text too, after its tables.
  if (sheets.isEmpty || textRows.isNotEmpty) {
    sheets.add(SheetData(unique('Text'), textRows));
  }
  return sheets;
}

String sanitizeSheetName(String name) {
  var n = name.replaceAll(RegExp(r'[\[\]\*\?/\\:]'), ' ').trim();
  if (n.startsWith("'")) n = n.substring(1);
  if (n.endsWith("'")) n = n.substring(0, n.length - 1);
  if (n.isEmpty) n = 'Sheet';
  // Excel reserves the name "History".
  if (n.toLowerCase() == 'history') n = 'History 1';
  return n.length > 31 ? n.substring(0, 31) : n;
}

/// A slide: a title and body blocks (paragraphs, list items, at most one
/// table).
class SlideData {
  SlideData(this.title, this.blocks, {this.notes});
  final String title;
  final List<DocBlock> blocks;
  final String? notes;

  TableBlock? get table =>
      blocks.whereType<TableBlock>().isEmpty ? null : blocks.whereType<TableBlock>().first;
}

const _maxTableRowsPerSlide = 12;
const _maxBlocksPerSlide = 9;

List<SlideData> toSlides(DocModel m) {
  if (isSlideModel(m)) {
    return [
      for (final s in m.sections)
        ..._splitSlide(s.name ?? '', s.blocks, notes: s.notes)
    ];
  }

  final slides = <SlideData>[];
  if (isSheetModel(m)) {
    for (final s in m.sections) {
      final rows = [
        for (final b in s.blocks)
          if (b is TableBlock) ...b.rows
      ];
      if (rows.isEmpty) {
        slides.add(SlideData(s.name ?? '', const []));
        continue;
      }
      slides.addAll(_chunkTable(s.name ?? '', TableBlock(rows, headerRow: true)));
    }
    return slides;
  }

  // Flowing document: a new slide at every level 0-2 heading.
  var title = m.title;
  var body = <DocBlock>[];
  var started = false;
  void flush() {
    if (started || body.isNotEmpty) {
      slides.addAll(_splitSlide(title, body));
    }
    body = <DocBlock>[];
  }

  for (final b in flattenToBlocks(m)) {
    if (b is HeadingBlock && b.level <= 2) {
      flush();
      title = b.text;
      started = true;
    } else if (b is PageBreakBlock) {
      if (body.isNotEmpty) {
        flush();
        started = false;
      }
    } else if (b is HeadingBlock) {
      body.add(ParagraphBlock([TextRun(b.text, bold: true)]));
    } else {
      body.add(b);
    }
  }
  flush();
  if (slides.isEmpty) slides.add(SlideData(m.title, const []));
  return slides;
}

List<SlideData> _splitSlide(String title, List<DocBlock> blocks,
    {String? notes}) {
  final out = <SlideData>[];
  var current = <DocBlock>[];
  var chars = 0;
  void push() {
    if (current.isNotEmpty) {
      out.add(SlideData(out.isEmpty ? title : '$title (cont.)', current,
          notes: out.isEmpty ? notes : null));
    }
    current = <DocBlock>[];
    chars = 0;
  }

  for (final b in blocks) {
    if (b is TableBlock) {
      push();
      final chunks = _chunkTable(out.isEmpty ? title : '$title (cont.)', b);
      if (out.isEmpty && chunks.isNotEmpty && notes != null) {
        chunks[0] = SlideData(chunks[0].title, chunks[0].blocks, notes: notes);
      }
      out.addAll(chunks);
    } else if (b is PageBreakBlock) {
      continue;
    } else {
      for (final piece in _splitLongBlock(b)) {
        final len = _blockLength(piece);
        if (current.isNotEmpty && chars + len > _maxCharsPerSlide) push();
        current.add(piece);
        chars += len;
        if (current.length >= _maxBlocksPerSlide) push();
      }
    }
  }
  push();
  if (out.isEmpty) out.add(SlideData(title, const [], notes: notes));
  return out;
}

/// About as much text as a slide shows legibly.
const _maxCharsPerSlide = 900;

int _blockLength(DocBlock b) => switch (b) {
      HeadingBlock h => h.text.length,
      ParagraphBlock p => p.text.length,
      ListItemBlock l => l.text.length,
      _ => 0,
    };

/// Splits a paragraph or list item longer than a slide into pieces, at
/// spaces where possible, keeping the run styles.
List<DocBlock> _splitLongBlock(DocBlock b) {
  final runs = switch (b) {
    ParagraphBlock p => p.runs,
    ListItemBlock l => l.runs,
    _ => null,
  };
  if (runs == null || runsText(runs).length <= _maxCharsPerSlide) return [b];
  final pieces = <List<TextRun>>[];
  var cur = <TextRun>[];
  var len = 0;
  for (final r in runs) {
    var text = r.text;
    while (text.isNotEmpty) {
      final room = _maxCharsPerSlide - len;
      if (text.length <= room) {
        cur.add(r.copyWith(text: text));
        len += text.length;
        break;
      }
      var cut = text.lastIndexOf(' ', room);
      if (cut <= 0) cut = room;
      if (cut > 0) cur.add(r.copyWith(text: text.substring(0, cut)));
      text = text.substring(cut).trimLeft();
      pieces.add(cur);
      cur = <TextRun>[];
      len = 0;
    }
  }
  if (cur.isNotEmpty) pieces.add(cur);
  return [
    for (final (i, p) in pieces.indexed)
      if (b is ListItemBlock)
        i == 0 ? ListItemBlock(p, level: b.level, ordered: b.ordered) : ParagraphBlock(p)
      else
        ParagraphBlock(p, align: (b as ParagraphBlock).align)
  ];
}

List<SlideData> _chunkTable(String title, TableBlock t) {
  final rows = t.rows;
  if (rows.length <= _maxTableRowsPerSlide) {
    return [SlideData(title, [t])];
  }
  final header = t.headerRow ? rows.first : null;
  final data = t.headerRow ? rows.sublist(1) : rows;
  final per = _maxTableRowsPerSlide - (header == null ? 0 : 1);
  final out = <SlideData>[];
  for (var i = 0; i < data.length; i += per) {
    final chunk = data.sublist(i, i + per > data.length ? data.length : i + per);
    out.add(SlideData(out.isEmpty ? title : '$title (cont.)', [
      TableBlock([?header, ...chunk], headerRow: header != null)
    ]));
  }
  return out;
}

/// Merges several models into one (for "merge into one file").
DocModel mergeModels(String title, List<DocModel> models) {
  if (models.length == 1) return models.first;
  final allSheets = models.every(isSheetModel);
  final allSlides = models.every(isSlideModel);
  if (allSheets || allSlides) {
    return DocModel(title: title, sections: [for (final m in models) ...m.sections]);
  }
  final blocks = <DocBlock>[];
  for (final (i, m) in models.indexed) {
    if (i > 0) blocks.add(const PageBreakBlock());
    blocks.addAll(flattenToBlocks(m));
  }
  return DocModel(title: title, sections: [DocSection(SectionKind.page, blocks)]);
}
