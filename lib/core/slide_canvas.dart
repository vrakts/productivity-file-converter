/// The look of a slide: positioned shapes, pictures, tables and styled
/// text, in points from the top-left corner. Readers that know the layout
/// of a presentation (PowerPoint .pptx) fill it in, so that PDF and image
/// output keeps pictures, colours and placement; every other writer uses
/// the slide's blocks.
library;

import 'dart:typed_data';

class SlideCanvas {
  SlideCanvas(this.width, this.height, this.items, {this.background});

  final double width;
  final double height;
  final SlideFill? background;
  final List<SlideItem> items;
}

/// Colours are ARGB integers.
class SlideFill {
  const SlideFill.solid(int this.color)
      : colors = const [],
        stops = const [],
        angle = 0,
        radial = false,
        centerX = 0.5,
        centerY = 0.5,
        image = null;
  const SlideFill.gradient(this.colors, this.stops, this.angle, {this.radial = false, this.centerX = 0.5, this.centerY = 0.5})
      : color = null,
        image = null;
  const SlideFill.image(Uint8List this.image)
      : color = null,
        colors = const [],
        stops = const [],
        angle = 0,
        radial = false,
        centerX = 0.5,
        centerY = 0.5;

  final int? color;

  /// Linear gradient: colours at stops 0..1, at [angle] degrees clockwise
  /// from left-to-right.
  final List<int> colors;
  final List<double> stops;
  final double angle;

  /// Radial gradient from ([centerX], [centerY]), fractions of the frame.
  final bool radial;
  final double centerX;
  final double centerY;
  final Uint8List? image;

  bool get isGradient => colors.length > 1;

  /// A single colour standing for this fill.
  int? get mainColor => color ?? (colors.isNotEmpty ? colors.first : null);
}

class SlideLine {
  const SlideLine(this.color, this.width, {this.dashed = false});
  final int color;
  final double width;
  final bool dashed;
}

/// Frame of an item, with clockwise rotation in degrees.
class SlideBox {
  const SlideBox(this.x, this.y, this.w, this.h, {this.rotation = 0, this.flipH = false, this.flipV = false});
  final double x;
  final double y;
  final double w;
  final double h;
  final double rotation;
  final bool flipH;
  final bool flipV;
}

/// One drawing command of a path, in the shape's own points.
class PathOp {
  const PathOp.move(this.x, this.y) : kind = 0, pts = const [];
  const PathOp.line(this.x, this.y) : kind = 1, pts = const [];
  const PathOp.cubic(this.pts, this.x, this.y) : kind = 2;
  const PathOp.close() : kind = 3, pts = const [], x = 0, y = 0;

  final int kind;

  /// Control points of a cubic curve: x1, y1, x2, y2.
  final List<double> pts;
  final double x;
  final double y;
}

/// Outline of a shape; [filled] is false for lines and open paths.
class SlidePath {
  const SlidePath(this.ops, {this.filled = true, this.stroked = true});
  final List<PathOp> ops;
  final bool filled;
  final bool stroked;
}

sealed class SlideItem {
  const SlideItem(this.box);
  final SlideBox box;
}

class SlideShape extends SlideItem {
  const SlideShape(super.box, {this.paths = const [], this.isRect = true, this.fill, this.line, this.text});

  /// Empty with [isRect]: the frame itself.
  final List<SlidePath> paths;
  final bool isRect;
  final SlideFill? fill;
  final SlideLine? line;
  final SlideText? text;
}

class SlidePicture extends SlideItem {
  const SlidePicture(super.box, this.bytes, {this.crop = const [0, 0, 0, 0], this.line});
  final Uint8List bytes;

  /// Fractions cut from the left, top, right and bottom.
  final List<double> crop;
  final SlideLine? line;
}

class SlideTableCell {
  const SlideTableCell(this.text, {this.fill, this.colSpan = 1, this.rowSpan = 1, this.covered = false, this.borders = const [null, null, null, null]});
  final SlideText text;
  final SlideFill? fill;
  final int colSpan;
  final int rowSpan;

  /// Part of a merged cell drawn by another cell.
  final bool covered;

  /// Left, top, right, bottom.
  final List<SlideLine?> borders;
}

class SlideTable extends SlideItem {
  const SlideTable(super.box, this.columns, this.rows, this.cells);
  final List<double> columns;
  final List<double> rows;
  final List<List<SlideTableCell>> cells;
}

enum SlideAnchor { top, middle, bottom }

class SlideText {
  const SlideText(this.paragraphs,
      {this.insets = const [7.2, 3.6, 7.2, 3.6], this.anchor = SlideAnchor.top, this.wrap = true, this.anchorCenter = false});
  final List<SlideParagraph> paragraphs;

  /// Left, top, right, bottom.
  final List<double> insets;
  final SlideAnchor anchor;
  final bool wrap;
  final bool anchorCenter;

  bool get isEmpty => paragraphs.every((p) => p.runs.every((r) => r.text.trim().isEmpty));
}

enum SlideAlign { left, center, right, justify }

class SlideParagraph {
  const SlideParagraph(this.runs,
      {this.align = SlideAlign.left,
      this.marginLeft = 0,
      this.indent = 0,
      this.bullet,
      this.bulletColor,
      this.bulletScale = 1,
      this.spaceBefore = 0,
      this.spaceAfter = 0,
      this.lineSpacing = 1,
      this.emptySize = 18});
  final List<SlideRun> runs;
  final SlideAlign align;
  final double marginLeft;
  final double indent;
  final String? bullet;
  final int? bulletColor;
  final double bulletScale;
  final double spaceBefore;
  final double spaceAfter;

  /// Multiple of single spacing.
  final double lineSpacing;

  /// Font size of an empty paragraph (its height).
  final double emptySize;
}

class SlideRun {
  const SlideRun(this.text,
      {this.size = 18,
      this.color = 0xFF000000,
      this.bold = false,
      this.italic = false,
      this.underline = false,
      this.strike = false,
      this.baseline = 0,
      this.font = ''});
  final String text;

  /// Office font name, lower case ('' for the default).
  final String font;
  final double size;
  final int color;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;

  /// Superscript (> 0) or subscript (< 0), as a fraction of the size.
  final double baseline;
}
