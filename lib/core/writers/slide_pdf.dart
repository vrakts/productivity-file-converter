/// Draws a [SlideCanvas] as a PDF page: background, shapes, pictures,
/// tables and styled text at their places.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../slide_canvas.dart';
import 'pdf_writer.dart' show PdfFontData;

class SlidePdfPainter {
  SlidePdfPainter({this.fonts});

  final PdfFontData? fonts;
  final _families = <String, List<pw.Font>?>{};

  /// Regular, bold, italic and bold italic for an Office font, when a
  /// same-width font is bundled (Calibri → Carlito, Cambria → Caladea,
  /// Times New Roman → Liberation Serif).
  List<pw.Font>? _family(String office) {
    final key = office.startsWith('calibri')
        ? 'calibri'
        : office.startsWith('cambria')
            ? 'cambria'
            : const {'times new roman', 'times', 'tms rmn', 'liberation serif'}.contains(office)
                ? 'times new roman'
                : office;
    return _families.putIfAbsent(key, () {
      final f = fonts?.families[key];
      if (f == null) return null;
      return [pw.Font.ttf(f.regular), pw.Font.ttf(f.bold), pw.Font.ttf(f.italic), pw.Font.ttf(f.boldItalic)];
    });
  }

  final _images = Map<Uint8List, pw.ImageProvider?>.identity();

  pw.Page page(SlideCanvas c) {
    return pw.Page(
      pageFormat: PdfPageFormat(c.width, c.height),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.SizedBox(
        width: c.width,
        height: c.height,
        child: pw.Stack(overflow: pw.Overflow.clip, children: [
          if (c.background != null) _place(SlideBox(0, 0, c.width, c.height), _fillBox(c.background!, c.width, c.height)),
          for (final item in c.items) ..._item(item),
        ]),
      ),
    );
  }

  pw.ImageProvider? _image(Uint8List bytes) => _images.putIfAbsent(bytes, () {
        final jpeg = bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
        final png = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50;
        if (jpeg || png) {
          try {
            return pw.MemoryImage(bytes);
          } on Object {
            // Decoded below.
          }
        }
        try {
          final decoded = img.decodeImage(bytes);
          if (decoded == null) return null;
          return pw.MemoryImage(img.encodePng(decoded));
        } on Object {
          return null;
        }
      });

  pw.Widget _place(SlideBox b, pw.Widget child) {
    var w = child;
    if (b.rotation % 360 != 0) w = pw.Transform.rotate(angle: -b.rotation * math.pi / 180, child: w);
    return pw.Positioned(
        left: b.x, top: b.y, child: pw.SizedBox(width: math.max(0, b.w), height: math.max(0, b.h), child: w));
  }

  List<pw.Widget> _item(SlideItem item) {
    final b = item.box;
    switch (item) {
      case SlideShape s:
        return [
          if (s.fill != null || s.line != null) _place(b, _shapeBody(s, b)),
          if (s.text != null) _place(b, _text(s.text!, b.w, b.h)),
        ];
      case SlidePicture p:
        final provider = _image(p.bytes);
        if (provider == null) return const [];
        return [_place(b, _picture(p, provider, b))];
      case SlideTable t:
        return _table(t);
    }
  }

  // -------------------------------------------------------------- shapes

  pw.Widget _shapeBody(SlideShape s, SlideBox b) {
    final fill = s.fill;
    if (s.isRect && fill != null && (fill.isGradient || fill.image != null)) {
      return pw.Stack(children: [
        _fillBox(fill, b.w, b.h),
        if (s.line != null) _paint(b, const [], true, null, s.line),
      ]);
    }
    return _paint(b, s.paths, s.isRect, fill?.mainColor, s.line);
  }

  pw.Widget _fillBox(SlideFill f, double w, double h) {
    if (f.image != null) {
      final provider = _image(f.image!);
      if (provider == null) return pw.SizedBox(width: w, height: h);
      return pw.Image(provider, width: w, height: h, fit: pw.BoxFit.fill);
    }
    if (f.isGradient && f.radial) {
      return pw.Container(
        width: w,
        height: h,
        decoration: pw.BoxDecoration(
          gradient: pw.RadialGradient(
            colors: [for (final c in f.colors) PdfColor.fromInt(c | 0xFF000000)],
            stops: f.stops,
            center: pw.Alignment(f.centerX * 2 - 1, 1 - f.centerY * 2),
            radius: 0.75,
          ),
        ),
      );
    }
    if (f.isGradient) {
      final a = f.angle * math.pi / 180;
      final dx = math.cos(a), dy = math.sin(a);
      return pw.Container(
        width: w,
        height: h,
        decoration: pw.BoxDecoration(
          gradient: pw.LinearGradient(
            colors: [for (final c in f.colors) PdfColor.fromInt(c | 0xFF000000)],
            stops: f.stops,
            begin: pw.Alignment(-dx, dy),
            end: pw.Alignment(dx, -dy),
          ),
        ),
      );
    }
    return _paint(SlideBox(0, 0, w, h), const [], true, f.color, null);
  }

  pw.Widget _paint(SlideBox b, List<SlidePath> paths, bool isRect, int? fill, SlideLine? line) {
    final w = b.w, h = b.h;
    final shapes = isRect
        ? [
            SlidePath([const PathOp.move(0, 0), PathOp.line(w, 0), PathOp.line(w, h), PathOp.line(0, h), const PathOp.close()])
          ]
        : paths;
    return pw.CustomPaint(
      size: PdfPoint(w, h),
      painter: (g, size) {
        double px(double x) => b.flipH ? w - x : x;
        double py(double y) => b.flipV ? y : h - y;
        void trace(SlidePath p) {
          for (final op in p.ops) {
            switch (op.kind) {
              case 0:
                g.moveTo(px(op.x), py(op.y));
              case 1:
                g.lineTo(px(op.x), py(op.y));
              case 2:
                g.curveTo(px(op.pts[0]), py(op.pts[1]), px(op.pts[2]), py(op.pts[3]), px(op.x), py(op.y));
              case 3:
                g.closePath();
            }
          }
        }

        for (final p in shapes) {
          if (fill != null && p.filled) {
            g.saveContext();
            final alpha = (fill >> 24 & 0xFF) / 255;
            if (alpha < 1) g.setGraphicState(PdfGraphicState(fillOpacity: alpha));
            g.setFillColor(PdfColor.fromInt(fill | 0xFF000000));
            trace(p);
            g.fillPath();
            g.restoreContext();
          }
          if (line != null && p.stroked && line.width > 0) {
            g.saveContext();
            final alpha = (line.color >> 24 & 0xFF) / 255;
            if (alpha < 1) g.setGraphicState(PdfGraphicState(strokeOpacity: alpha));
            g.setStrokeColor(PdfColor.fromInt(line.color | 0xFF000000));
            g.setLineWidth(line.width);
            if (line.dashed) g.setLineDashPattern([line.width * 3, line.width * 2]);
            trace(p);
            g.strokePath();
            g.restoreContext();
          }
        }
      },
    );
  }

  pw.Widget _picture(SlidePicture p, pw.ImageProvider provider, SlideBox b) {
    final c = p.crop;
    final keepW = 1 - c[0] - c[2], keepH = 1 - c[1] - c[3];
    pw.Widget image;
    if (keepW <= 0.01 || keepH <= 0.01 || c.every((v) => v == 0)) {
      image = pw.Image(provider, width: b.w, height: b.h, fit: pw.BoxFit.fill);
    } else {
      final fullW = b.w / keepW, fullH = b.h / keepH;
      image = pw.ClipRect(
        child: pw.SizedBox(
          width: b.w,
          height: b.h,
          child: pw.Stack(overflow: pw.Overflow.visible, children: [
            pw.Positioned(
              left: -c[0] * fullW,
              top: -c[1] * fullH,
              child: pw.Image(provider, width: fullW, height: fullH, fit: pw.BoxFit.fill),
            ),
          ]),
        ),
      );
    }
    if (p.line == null) return image;
    return pw.Stack(children: [image, _paint(SlideBox(0, 0, b.w, b.h), const [], true, null, p.line)]);
  }

  // ---------------------------------------------------------------- text

  pw.Widget _text(SlideText t, double w, double h) {
    final innerW = math.max(1.0, w - t.insets[0] - t.insets[2]);
    final innerH = math.max(1.0, h - t.insets[1] - t.insets[3]);
    final column = pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [for (final p in t.paragraphs) _paragraph(p, innerW, t.wrap)],
    );
    return pw.Padding(
      padding: pw.EdgeInsets.fromLTRB(t.insets[0], t.insets[1], t.insets[2], t.insets[3]),
      child: pw.SizedBox(
        width: innerW,
        height: innerH,
        // Text that does not fit spills over the frame, as in PowerPoint.
        child: pw.OverflowBox(
          minWidth: innerW,
          maxWidth: innerW,
          minHeight: 0,
          maxHeight: 100000,
          alignment: switch (t.anchor) {
            SlideAnchor.top => pw.Alignment.topLeft,
            SlideAnchor.middle => pw.Alignment.centerLeft,
            SlideAnchor.bottom => pw.Alignment.bottomLeft,
          },
          child: column,
        ),
      ),
    );
  }

  pw.TextStyle _style(SlideRun r, {double? size, int? color}) {
    final family = _family(r.font);
    return pw.TextStyle(
        fontNormal: family?[0],
        fontBold: family?[1],
        fontItalic: family?[2],
        fontBoldItalic: family?[3],
        fontSize: math.max(1, size ?? r.size),
        color: PdfColor.fromInt((color ?? r.color) | 0xFF000000),
        fontWeight: r.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        fontStyle: r.italic ? pw.FontStyle.italic : pw.FontStyle.normal,
        decoration: r.underline && r.strike
            ? pw.TextDecoration.combine([pw.TextDecoration.underline, pw.TextDecoration.lineThrough])
            : r.underline
                ? pw.TextDecoration.underline
                : r.strike
                    ? pw.TextDecoration.lineThrough
                    : null,
      );
  }

  pw.Widget _paragraph(SlideParagraph p, double width, bool wrap) {
    final runs = p.runs.where((r) => r.text.isNotEmpty).toList();
    final size = runs.isEmpty ? p.emptySize : runs.map((r) => r.size).reduce(math.max);
    final pad = pw.EdgeInsets.only(top: p.spaceBefore, bottom: p.spaceAfter);
    if (runs.every((r) => r.text.trim().isEmpty && !r.text.contains('\n'))) {
      return pw.Padding(padding: pad, child: pw.SizedBox(width: width, height: p.emptySize * 1.2 * p.lineSpacing));
    }
    // Extra leading between lines; tighter spacing keeps single spacing.
    final extra = math.max(0.0, (p.lineSpacing - 1) * size * 1.2);
    final spans = [
      for (final r in runs)
        pw.TextSpan(
          text: r.text,
          style: _style(r, size: r.baseline != 0 ? r.size * 0.7 : null).copyWith(lineSpacing: extra),
          baseline: r.baseline * r.size,
        )
    ];
    final align = switch (p.align) {
      SlideAlign.left => pw.TextAlign.left,
      SlideAlign.center => pw.TextAlign.center,
      SlideAlign.right => pw.TextAlign.right,
      SlideAlign.justify => pw.TextAlign.justify,
    };
    final rich = pw.RichText(text: pw.TextSpan(children: spans), textAlign: align, softWrap: wrap);

    final left = math.max(0.0, p.marginLeft);
    if (p.bullet == null) {
      return pw.Padding(
        padding: pad.copyWith(left: math.min(left, width * 0.8)),
        child: pw.SizedBox(width: math.max(1, width - math.min(left, width * 0.8)), child: rich),
      );
    }
    final first = runs.first;
    final bulletSize = first.size * p.bulletScale;
    final bulletX = math.max(0.0, p.marginLeft + p.indent);
    var textX = left;
    if (textX < bulletX + bulletSize * 0.6) textX = bulletX + bulletSize * 0.9;
    textX = math.min(textX, width * 0.8);
    final bulletW = math.max(1.0, textX - math.min(bulletX, textX - 1));
    return pw.Padding(
      padding: pad,
      child: pw.SizedBox(
        width: width,
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: textX - bulletW),
          pw.SizedBox(
            width: bulletW,
            // In the base font, which has every bullet symbol.
            child: pw.Text(p.bullet!,
                softWrap: false,
                style: _style(SlideRun('', color: first.color, bold: first.bold), size: bulletSize, color: p.bulletColor)
                    .copyWith(lineSpacing: extra)),
          ),
          pw.Expanded(child: rich),
        ]),
      ),
    );
  }

  // --------------------------------------------------------------- table

  List<pw.Widget> _table(SlideTable t) {
    final out = <pw.Widget>[];
    final xs = [0.0];
    for (final c in t.columns) {
      xs.add(xs.last + c);
    }
    final ys = [0.0];
    for (final r in t.rows) {
      ys.add(ys.last + r);
    }
    final lines = <(double, double, double, double, SlideLine)>[];
    for (final (ri, row) in t.cells.indexed) {
      if (ri >= t.rows.length) break;
      for (final (ci, cell) in row.indexed) {
        if (cell.covered || ci >= t.columns.length) continue;
        final x0 = xs[ci], y0 = ys[ri];
        final x1 = xs[math.min(ci + cell.colSpan, t.columns.length)];
        final y1 = ys[math.min(ri + cell.rowSpan, t.rows.length)];
        final box = SlideBox(t.box.x + x0, t.box.y + y0, x1 - x0, y1 - y0);
        if (cell.fill != null) out.add(_place(box, _fillBox(cell.fill!, box.w, box.h)));
        if (!cell.text.isEmpty) out.add(_place(box, _text(cell.text, box.w, box.h)));
        final b = cell.borders;
        if (b[0] != null) lines.add((x0, y0, x0, y1, b[0]!));
        if (b[1] != null) lines.add((x0, y0, x1, y0, b[1]!));
        if (b[2] != null) lines.add((x1, y0, x1, y1, b[2]!));
        if (b[3] != null) lines.add((x0, y1, x1, y1, b[3]!));
      }
    }
    if (lines.isNotEmpty) {
      final w = xs.last, h = ys.last;
      out.add(pw.Positioned(
        left: t.box.x,
        top: t.box.y,
        child: pw.CustomPaint(
          size: PdfPoint(w, h),
          painter: (g, size) {
            for (final (x0, y0, x1, y1, l) in lines) {
              if (l.width <= 0) continue;
              g
                ..setStrokeColor(PdfColor.fromInt(l.color | 0xFF000000))
                ..setLineWidth(l.width)
                ..moveTo(x0, h - y0)
                ..lineTo(x1, h - y1)
                ..strokePath();
            }
          },
        ),
      ));
    }
    return out;
  }
}
