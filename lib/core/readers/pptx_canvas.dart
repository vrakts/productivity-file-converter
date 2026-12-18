/// Builds the look of PowerPoint (.pptx) slides ([SlideCanvas]): shapes,
/// pictures, tables, backgrounds and styled text, with the placement and
/// styles each slide inherits from its layout, master and theme.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../slide_canvas.dart';
import '../util.dart';
import 'ooxml_rels.dart';

const _emu = 12700.0; // EMU per point

class _Part {
  _Part(this.path, this.doc, this.rels, this.types);
  final String path;
  final XmlDocument doc;
  final Map<String, String> rels;
  final Map<String, String> types;

  XmlElement get root => doc.rootElement;

  String? target(String typeSuffix) {
    for (final e in types.entries) {
      if (e.value.endsWith(typeSuffix)) return rels[e.key];
    }
    return null;
  }

  XmlElement? get tree => root.child('cSld')?.child('spTree');
}

class _Theme {
  final colors = <String, int>{};
  List<XmlElement> fills = const [];
  List<XmlElement> bgFills = const [];
  List<XmlElement> lines = const [];
  String majorFont = '';
  String minorFont = '';
}

class _Master {
  _Master(this.part, this.theme, this.clrMap);
  final _Part part;
  final _Theme theme;
  final Map<String, String> clrMap;
}

/// Colours and pictures resolved in the context of one part.
class _Ctx {
  _Ctx(this.part, this.master, this.clrMap);
  final _Part part;
  final _Master master;
  final Map<String, String> clrMap;
  _Theme get theme => master.theme;
}

/// Coordinates of a group's children mapped to slide points.
class _Xf {
  const _Xf(this.ox, this.oy, this.sx, this.sy);
  const _Xf.identity() : ox = 0, oy = 0, sx = 1 / _emu, sy = 1 / _emu;
  final double ox, oy, sx, sy;
}

class PptxCanvasBuilder {
  PptxCanvasBuilder(this.pkg, XmlDocument presentation) {
    final sz = presentation.rootElement.child('sldSz');
    width = (double.tryParse(sz?.attr('cx') ?? '') ?? 9144000) / _emu;
    height = (double.tryParse(sz?.attr('cy') ?? '') ?? 6858000) / _emu;
    defaultText = presentation.rootElement.child('defaultTextStyle');
    final ts = pkg.xml('ppt/tableStyles.xml');
    if (ts != null) {
      for (final s in ts.rootElement.childrenNamed('tblStyle')) {
        final id = s.attr('styleId');
        if (id != null) _tableStyles[id] = s;
      }
    }
  }

  final ZipPackage pkg;
  late final double width;
  late final double height;
  XmlElement? defaultText;
  final _parts = <String, _Part?>{};
  final _masters = <String, _Master>{};
  final _tableStyles = <String, XmlElement>{};
  int _slideNumber = 0;

  _Part? _part(String path) => _parts.putIfAbsent(path, () {
        final doc = pkg.xml(path);
        if (doc == null) return null;
        return _Part(path, doc, readRels(pkg, path), readRelTypes(pkg, path));
      });

  _Master? _master(String path) {
    final cached = _masters[path];
    if (cached != null) return cached;
    final part = _part(path);
    if (part == null) return null;
    final theme = _Theme();
    final themePart = part.target('/theme');
    final t = themePart == null ? null : pkg.xml(themePart);
    final elements = t?.rootElement.child('themeElements');
    final scheme = elements?.child('clrScheme');
    if (scheme != null) {
      for (final c in scheme.childElements) {
        final v = _baseColor(c.childElements.firstOrNull);
        if (v != null) theme.colors[c.local] = v;
      }
    }
    final fonts = elements?.child('fontScheme');
    theme.majorFont = fonts?.child('majorFont')?.child('latin')?.attr('typeface') ?? '';
    theme.minorFont = fonts?.child('minorFont')?.child('latin')?.attr('typeface') ?? '';
    final fmt = elements?.child('fmtScheme');
    theme.fills = fmt?.child('fillStyleLst')?.childElements.toList() ?? const [];
    theme.bgFills = fmt?.child('bgFillStyleLst')?.childElements.toList() ?? const [];
    theme.lines = fmt?.child('lnStyleLst')?.childElements.toList() ?? const [];
    final map = <String, String>{};
    for (final a in part.root.child('clrMap')?.attributes ?? const <XmlAttribute>[]) {
      map[a.name.local] = a.value;
    }
    return _masters[path] = _Master(part, theme, map);
  }

  /// The look of one slide, or null when it cannot be built.
  SlideCanvas? build(String slidePath, int number) {
    _slideNumber = number;
    final slide = _part(slidePath);
    if (slide == null) return null;
    final layoutPath = slide.target('/slideLayout');
    final layout = layoutPath == null ? null : _part(layoutPath);
    final masterPath = layout?.target('/slideMaster');
    final master = masterPath == null ? null : _master(masterPath);
    if (layout == null || master == null) return null;

    Map<String, String> mapOf(_Part p, Map<String, String> base) {
      final o = p.root.child('clrMapOvr')?.child('overrideClrMapping');
      if (o == null) return base;
      return {for (final a in o.attributes) a.name.local: a.value};
    }

    final masterCtx = _Ctx(master.part, master, master.clrMap);
    final layoutCtx = _Ctx(layout, master, mapOf(layout, master.clrMap));
    final slideCtx = _Ctx(slide, master, mapOf(slide, layoutCtx.clrMap));

    final items = <SlideItem>[];
    final showMaster = slide.root.attr('showMasterSp') != '0';
    if (showMaster && layout.root.attr('showMasterSp') != '0') {
      _tree(master.part.tree, masterCtx, const _Xf.identity(), items, decorOnly: true);
    }
    if (showMaster) _tree(layout.tree, layoutCtx, const _Xf.identity(), items, decorOnly: true, layoutPart: layout);
    _tree(slide.tree, slideCtx, const _Xf.identity(), items, layoutPart: layout);

    SlideFill? background;
    for (final (p, c) in [(slide, slideCtx), (layout, layoutCtx), (master.part, masterCtx)]) {
      final bg = p.root.child('cSld')?.child('bg');
      if (bg == null) continue;
      background = _background(bg, c);
      break;
    }
    return SlideCanvas(width, height, items, background: background ?? const SlideFill.solid(0xFFFFFFFF));
  }

  SlideFill? _background(XmlElement bg, _Ctx c) {
    final pr = bg.child('bgPr');
    if (pr != null) return _fill(pr, c).$2;
    final ref = bg.child('bgRef');
    if (ref == null) return null;
    final idx = int.tryParse(ref.attr('idx') ?? '') ?? 0;
    final ph = _color(ref, c);
    final list = idx >= 1001 ? c.theme.bgFills : c.theme.fills;
    final i = idx >= 1001 ? idx - 1001 : idx - 1;
    if (i < 0 || i >= list.length) return ph == null ? null : SlideFill.solid(ph);
    final f = _fillOf(list[i], c, ph);
    return f ?? (ph == null ? null : SlideFill.solid(ph));
  }

  // ---------------------------------------------------------------- shapes

  void _tree(XmlElement? tree, _Ctx c, _Xf xf, List<SlideItem> out, {bool decorOnly = false, _Part? layoutPart}) {
    if (tree == null) return;
    for (final e in tree.childElements) {
      try {
        _element(e, c, xf, out, decorOnly: decorOnly, layoutPart: layoutPart);
      } on FormatException {
        // A damaged shape is left out.
      } on RangeError {
        // Same.
      }
    }
  }

  void _element(XmlElement e, _Ctx c, _Xf xf, List<SlideItem> out, {required bool decorOnly, _Part? layoutPart}) {
    switch (e.local) {
      case 'sp' || 'cxnSp':
        if (_hidden(e)) return;
        final ph = _ph(e);
        if (decorOnly && ph != null) return;
        final shape = _shape(e, c, xf, ph, layoutPart);
        if (shape != null) out.add(shape);
      case 'pic':
        if (_hidden(e)) return;
        final ph = _ph(e);
        if (decorOnly && ph != null) return;
        final pic = _picture(e, c, xf, ph, layoutPart);
        if (pic != null) out.add(pic);
      case 'grpSp':
        if (_hidden(e)) return;
        final x = e.child('grpSpPr')?.child('xfrm');
        _tree(e, c, _groupXf(x, xf), out, decorOnly: decorOnly, layoutPart: layoutPart);
      case 'graphicFrame':
        if (_hidden(e)) return;
        if (decorOnly && _ph(e) != null) return;
        final data = e.child('graphic')?.child('graphicData');
        final tbl = data?.child('tbl');
        final box = _box(e.child('xfrm'), xf);
        if (tbl != null && box != null) {
          out.add(_table(tbl, box, c));
        } else if (data != null && box != null) {
          _diagram(data, c, box, out);
        }
      case 'AlternateContent':
        final choice = e.child('Fallback') ?? e.child('Choice');
        if (choice != null) _tree(choice, c, xf, out, decorOnly: decorOnly, layoutPart: layoutPart);
    }
  }

  /// SmartArt: the shapes PowerPoint saved for the diagram's look.
  void _diagram(XmlElement data, _Ctx c, SlideBox box, List<SlideItem> out) {
    final rel = data.child('relIds');
    if (rel == null) return;
    String? drawing;
    for (final e in c.part.types.entries) {
      if (e.value.endsWith('/diagramDrawing')) drawing = c.part.rels[e.key];
    }
    if (drawing == null) return;
    final p = _part(drawing);
    final tree = p?.root.child('spTree');
    if (p == null || tree == null) return;
    final xf = _Xf(box.x, box.y, 1 / _emu, 1 / _emu);
    _tree(tree, _Ctx(p, c.master, c.clrMap), xf, out);
  }

  static bool _hidden(XmlElement e) {
    for (final nv in e.childElements) {
      if (nv.local.startsWith('nv')) return nv.child('cNvPr')?.attr('hidden') == '1';
    }
    return false;
  }

  static XmlElement? _ph(XmlElement e) {
    for (final nv in e.childElements) {
      if (nv.local.startsWith('nv')) return nv.child('nvPr')?.child('ph');
    }
    return null;
  }

  static String _phType(XmlElement ph) => ph.attr('type') ?? 'body';

  /// The layout and master shapes a placeholder inherits from.
  List<XmlElement> _inherited(XmlElement ph, _Ctx c, _Part? layout) {
    final out = <XmlElement>[];
    final type = _phType(ph);
    final idx = ph.attr('idx');
    bool sameKind(String a, String b) {
      const titles = {'title', 'ctrTitle'};
      if (titles.contains(a) && titles.contains(b)) return true;
      const bodies = {'body', 'obj', 'subTitle'};
      if (bodies.contains(a) && bodies.contains(b)) return true;
      return a == b;
    }

    XmlElement? find(_Part? p, {required bool byIdx}) {
      final tree = p?.tree;
      if (tree == null) return null;
      XmlElement? typeMatch;
      for (final e in tree.descendantElements) {
        if (e.local != 'sp' && e.local != 'pic') continue;
        final other = _ph(e);
        if (other == null) continue;
        if (byIdx && idx != null && other.attr('idx') == idx) return e;
        if (typeMatch == null && _phType(other) == type) typeMatch = e;
      }
      if (typeMatch != null) return typeMatch;
      for (final e in tree.descendantElements) {
        if (e.local != 'sp') continue;
        final other = _ph(e);
        if (other != null && sameKind(_phType(other), type)) return e;
      }
      return null;
    }

    if (layout != null && c.part != layout && c.part != c.master.part) {
      final l = find(layout, byIdx: true);
      if (l != null) out.add(l);
    }
    if (c.part != c.master.part) {
      final m = find(c.master.part, byIdx: false);
      if (m != null) out.add(m);
    }
    return out;
  }

  static XmlElement? _spPr(XmlElement e) => e.child('spPr');

  SlideBox? _box(XmlElement? xfrm, _Xf xf) {
    final off = xfrm?.child('off');
    final ext = xfrm?.child('ext');
    if (off == null || ext == null) return null;
    final x = double.tryParse(off.attr('x') ?? '') ?? 0;
    final y = double.tryParse(off.attr('y') ?? '') ?? 0;
    final w = double.tryParse(ext.attr('cx') ?? '') ?? 0;
    final h = double.tryParse(ext.attr('cy') ?? '') ?? 0;
    return SlideBox(xf.ox + x * xf.sx, xf.oy + y * xf.sy, w * xf.sx, h * xf.sy,
        rotation: (double.tryParse(xfrm!.attr('rot') ?? '') ?? 0) / 60000,
        flipH: xfrm.attr('flipH') == '1',
        flipV: xfrm.attr('flipV') == '1');
  }

  _Xf _groupXf(XmlElement? x, _Xf parent) {
    double v(XmlElement? e, String a) => double.tryParse(e?.attr(a) ?? '') ?? 0;
    final off = x?.child('off'), ext = x?.child('ext');
    final chOff = x?.child('chOff'), chExt = x?.child('chExt');
    if (off == null || ext == null) return parent;
    final cw = v(chExt, 'cx'), ch = v(chExt, 'cy');
    final sx = cw > 0 ? v(ext, 'cx') / cw : 1.0;
    final sy = ch > 0 ? v(ext, 'cy') / ch : 1.0;
    // child x → off.x + (x - chOff.x) * sx, then the parent mapping.
    return _Xf(parent.ox + (v(off, 'x') - v(chOff, 'x') * sx) * parent.sx,
        parent.oy + (v(off, 'y') - v(chOff, 'y') * sy) * parent.sy, parent.sx * sx, parent.sy * sy);
  }

  SlideShape? _shape(XmlElement sp, _Ctx c, _Xf xf, XmlElement? ph, _Part? layout) {
    final from = ph == null ? const <XmlElement>[] : _inherited(ph, c, layout);
    final spPr = _spPr(sp);
    var box = _box(spPr?.child('xfrm'), xf);
    for (final f in from) {
      box ??= _box(_spPr(f)?.child('xfrm'), const _Xf.identity());
    }
    if (box == null) return null;

    // Geometry.
    XmlElement? geom = spPr?.child('prstGeom') ?? spPr?.child('custGeom');
    for (final f in from) {
      geom ??= _spPr(f)?.child('prstGeom') ?? _spPr(f)?.child('custGeom');
    }
    final paths = geom == null ? const <SlidePath>[] : _geometry(geom, box.w, box.h);
    final isRect = geom == null || (geom.local == 'prstGeom' && geom.attr('prst') == 'rect');
    final isLine = sp.local == 'cxnSp' ||
        (geom?.local == 'prstGeom' && const {'line', 'straightConnector1'}.contains(geom!.attr('prst')));

    // Fill and outline: own, the shape style, then inherited.
    final style = sp.child('style');
    var (fillSet, fill) = _fill(spPr, c);
    if (!fillSet && !isLine && _refIdx(style?.child('fillRef')) > 0) {
      fill = _styleFill(style!.child('fillRef'), c);
      fillSet = true;
    }
    for (final f in from) {
      if (fillSet) break;
      (fillSet, fill) = _fill(_spPr(f), c);
      if (!fillSet && _refIdx(f.child('style')?.child('fillRef')) > 0) {
        fill = _styleFill(f.child('style')!.child('fillRef'), c);
        fillSet = true;
      }
    }
    var (lineSet, line) = _line(spPr?.child('ln'), c);
    if (!lineSet && _refIdx(style?.child('lnRef')) > 0) {
      line = _styleLine(style!.child('lnRef'), spPr?.child('ln'), c);
      lineSet = true;
    }
    for (final f in from) {
      if (lineSet) break;
      (lineSet, line) = _line(_spPr(f)?.child('ln'), c);
    }

    // Text.
    SlideText? text;
    final txBody = sp.child('txBody');
    if (txBody != null) {
      final fontColor = style == null ? null : _color(style.child('fontRef'), c);
      text = _text(txBody, c, ph: ph, inherited: from, fontColor: fontColor);
      if (text.isEmpty) {
        text = null;
      } else if (geom != null && geom.local == 'prstGeom') {
        final extra = _textArea(geom, box.w, box.h);
        if (extra != null) {
          final t = text;
          text = SlideText(t.paragraphs,
              insets: [for (var i = 0; i < 4; i++) t.insets[i] + extra[i]],
              anchor: t.anchor,
              wrap: t.wrap,
              anchorCenter: t.anchorCenter);
        }
      }
    }
    // Empty placeholders are not shown.
    if (ph != null && text == null && fill == null && line == null) return null;
    if (fill == null && line == null && text == null) return null;
    return SlideShape(box, paths: isRect ? const [] : paths, isRect: isRect, fill: fill, line: line, text: text);
  }

  SlidePicture? _picture(XmlElement pic, _Ctx c, _Xf xf, XmlElement? ph, _Part? layout) {
    final from = ph == null ? const <XmlElement>[] : _inherited(ph, c, layout);
    var box = _box(_spPr(pic)?.child('xfrm'), xf);
    for (final f in from) {
      box ??= _box(_spPr(f)?.child('xfrm'), const _Xf.identity());
    }
    final blipFill = pic.child('blipFill');
    final bytes = _blip(blipFill?.child('blip'), c.part);
    if (box == null || bytes == null) return null;
    final src = blipFill?.child('srcRect');
    double cut(String a) => ((double.tryParse(src?.attr(a) ?? '') ?? 0) / 100000).clamp(-1.0, 0.99);
    final (lineSet, line) = _line(_spPr(pic)?.child('ln'), c);
    return SlidePicture(box, bytes, crop: [cut('l'), cut('t'), cut('r'), cut('b')], line: lineSet ? line : null);
  }

  Uint8List? _blip(XmlElement? blip, _Part part) {
    final id = blip?.attributes.where((a) => a.name.local == 'embed').firstOrNull?.value;
    final path = id == null ? null : part.rels[id];
    if (path == null) return null;
    final lower = path.toLowerCase();
    // Windows metafiles cannot be drawn here.
    if (lower.endsWith('.emf') || lower.endsWith('.wmf') || lower.endsWith('.svg')) return null;
    return _media.putIfAbsent(path, () => pkg.bytes(path));
  }

  final _media = <String, Uint8List?>{};

  // ------------------------------------------------------------- geometry

  List<SlidePath> _geometry(XmlElement geom, double w, double h) {
    if (geom.local == 'custGeom') return _custom(geom, w, h);
    final adj = <String, double>{};
    for (final gd in geom.child('avLst')?.childrenNamed('gd') ?? const <XmlElement>[]) {
      final f = gd.attr('fmla') ?? '';
      final m = RegExp(r'val\s+(-?\d+)').firstMatch(f);
      if (m != null) adj[gd.attr('name') ?? ''] = double.parse(m.group(1)!);
    }
    double a(String name, double def) => (adj[name] ?? def) / 100000;
    final ss = math.min(w, h);
    List<PathOp> poly(List<(double, double)> pts) => [
          PathOp.move(pts.first.$1, pts.first.$2),
          for (final p in pts.skip(1)) PathOp.line(p.$1, p.$2),
          const PathOp.close(),
        ];
    switch (geom.attr('prst')) {
      case 'line' || 'straightConnector1' || 'bentConnector1':
        return [SlidePath([const PathOp.move(0, 0), PathOp.line(w, h)], filled: false)];
      case 'roundRect' || 'flowChartAlternateProcess':
        return [SlidePath(_roundRect(w, h, ss * a('adj', 16667)))];
      case 'flowChartTerminator':
        return [SlidePath(_roundRect(w, h, ss / 2))];
      case 'ellipse' || 'flowChartConnector':
        return [SlidePath(_ellipse(w / 2, h / 2, w / 2, h / 2))];
      case 'pie' || 'blockArc' || 'arc' || 'chord':
        final st = (adj['adj1'] ?? (geom.attr('prst') == 'pie' ? 0 : 10800000)) / 60000 * math.pi / 180;
        var en = (adj['adj2'] ?? (geom.attr('prst') == 'pie' ? 16200000 : 0)) / 60000 * math.pi / 180;
        if (en <= st) en += 2 * math.pi;
        final arc = _arc(w / 2, h / 2, w / 2, h / 2, st, en);
        switch (geom.attr('prst')) {
          case 'pie':
            return [SlidePath([PathOp.move(w / 2, h / 2), PathOp.line(arc.first.x, arc.first.y), ...arc.skip(1), const PathOp.close()])];
          case 'arc':
            return [SlidePath(arc, filled: false)];
          case 'chord':
            return [SlidePath([...arc, const PathOp.close()])];
          default: // blockArc: a ring segment.
            final t = ss * a('adj3', 25000);
            final inner = _arc(w / 2, h / 2, w / 2 - t, h / 2 - t, en, st, reverse: true);
            return [SlidePath([...arc, PathOp.line(inner.first.x, inner.first.y), ...inner.skip(1), const PathOp.close()])];
        }
      case 'donut' || 'cloud' || 'flowChartMagneticDisk' || 'can':
        return [SlidePath(_ellipse(w / 2, h / 2, w / 2, h / 2))];
      case 'wedgeRoundRectCallout' || 'round1Rect' || 'round2SameRect' || 'round2DiagRect' || 'snipRoundRect' ||
            'cube' || 'bevel' || 'plaque' || 'foldedCorner' || 'frame':
        return [SlidePath(_roundRect(w, h, ss * 0.1))];
      case 'wedgeEllipseCallout' || 'cloudCallout':
        return [SlidePath(_ellipse(w / 2, h / 2, w / 2, h / 2))];
      case 'triangle' || 'flowChartExtract':
        return [SlidePath(poly([(w * a('adj', 50000), 0), (w, h), (0, h)]))];
      case 'rtTriangle':
        return [SlidePath(poly([(0, 0), (w, h), (0, h)]))];
      case 'diamond' || 'flowChartDecision':
        return [SlidePath(poly([(w / 2, 0), (w, h / 2), (w / 2, h), (0, h / 2)]))];
      case 'parallelogram' || 'flowChartInputOutput':
        final d = ss * a('adj', 25000);
        return [SlidePath(poly([(d, 0), (w, 0), (w - d, h), (0, h)]))];
      case 'trapezoid':
        final d = ss * a('adj', 25000);
        return [SlidePath(poly([(d, 0), (w - d, 0), (w, h), (0, h)]))];
      case 'hexagon':
        final d = ss * a('adj', 25000);
        return [SlidePath(poly([(d, 0), (w - d, 0), (w, h / 2), (w - d, h), (d, h), (0, h / 2)]))];
      case 'octagon':
        final d = ss * a('adj', 29289);
        return [SlidePath(poly([(d, 0), (w - d, 0), (w, d), (w, h - d), (w - d, h), (d, h), (0, h - d), (0, d)]))];
      case 'pentagon':
        return [SlidePath(poly([(w / 2, 0), (w, h * 0.38), (w * 0.81, h), (w * 0.19, h), (0, h * 0.38)]))];
      case 'homePlate':
        final d = ss * a('adj', 50000);
        return [SlidePath(poly([(0, 0), (w - d, 0), (w, h / 2), (w - d, h), (0, h)]))];
      case 'chevron':
        final d = ss * a('adj', 50000);
        return [SlidePath(poly([(0, 0), (w - d, 0), (w, h / 2), (w - d, h), (0, h), (d, h / 2)]))];
      case 'rightArrow' || 'stripedRightArrow' || 'notchedRightArrow':
        final t = h * a('adj1', 50000) / 2, d = ss * a('adj2', 50000);
        return [SlidePath(poly([(0, h / 2 - t), (w - d, h / 2 - t), (w - d, 0), (w, h / 2), (w - d, h), (w - d, h / 2 + t), (0, h / 2 + t)]))];
      case 'leftArrow':
        final t = h * a('adj1', 50000) / 2, d = ss * a('adj2', 50000);
        return [SlidePath(poly([(w, h / 2 - t), (d, h / 2 - t), (d, 0), (0, h / 2), (d, h), (d, h / 2 + t), (w, h / 2 + t)]))];
      case 'leftRightArrow':
        final t = h * a('adj1', 50000) / 2, d = ss * a('adj2', 50000);
        return [
          SlidePath(poly([(0, h / 2), (d, 0), (d, h / 2 - t), (w - d, h / 2 - t), (w - d, 0), (w, h / 2), (w - d, h), (w - d, h / 2 + t), (d, h / 2 + t), (d, h)]))
        ];
      case 'upArrow':
        final t = w * a('adj1', 50000) / 2, d = ss * a('adj2', 50000);
        return [SlidePath(poly([(w / 2 - t, h), (w / 2 - t, d), (0, d), (w / 2, 0), (w, d), (w / 2 + t, d), (w / 2 + t, h)]))];
      case 'downArrow':
        final t = w * a('adj1', 50000) / 2, d = ss * a('adj2', 50000);
        return [SlidePath(poly([(w / 2 - t, 0), (w / 2 + t, 0), (w / 2 + t, h - d), (w, h - d), (w / 2, h), (0, h - d), (w / 2 - t, h - d)]))];
      case 'plus':
        final d = ss * a('adj', 25000);
        return [SlidePath(poly([(d, 0), (w - d, 0), (w - d, d), (w, d), (w, h - d), (w - d, h - d), (w - d, h), (d, h), (d, h - d), (0, h - d), (0, d), (d, d)]))];
      case 'star5':
        final pts = <(double, double)>[];
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? 1.0 : 0.38;
          final ang = -math.pi / 2 + i * math.pi / 5;
          pts.add((w / 2 + w / 2 * r * math.cos(ang), h / 2 + h / 2 * r * math.sin(ang)));
        }
        return [SlidePath(poly(pts))];
      default:
        return [SlidePath(poly([(0, 0), (w, 0), (w, h), (0, h)]))];
    }
  }

  /// How far the text area of a preset shape lies inside its frame
  /// (left, top, right, bottom), as PowerPoint defines it.
  static List<double>? _textArea(XmlElement geom, double w, double h) {
    double adj(String name, double def) {
      for (final gd in geom.child('avLst')?.childrenNamed('gd') ?? const <XmlElement>[]) {
        if (gd.attr('name') != name) continue;
        final m = RegExp(r'val\s+(-?\d+)').firstMatch(gd.attr('fmla') ?? '');
        if (m != null) return double.parse(m.group(1)!) / 100000;
      }
      return def / 100000;
    }

    final ss = math.min(w, h);
    switch (geom.attr('prst')) {
      case 'ellipse' || 'flowChartConnector':
        return [w * 0.1464, h * 0.1464, w * 0.1464, h * 0.1464];
      case 'roundRect':
        final r = ss * adj('adj', 16667) * 0.2929;
        return [r, r, r, r];
      case 'triangle':
        final a = adj('adj', 50000);
        return [w * a / 2, h / 2, w - (w * a + w) / 2, 0];
      case 'rtTriangle':
        return [w / 12, h * 7 / 12, w * 5 / 12, h / 12];
      case 'diamond' || 'flowChartDecision':
        return [w / 4, h / 4, w / 4, h / 4];
      case 'hexagon' || 'octagon' || 'parallelogram' || 'trapezoid':
        final d = ss * adj('adj', 25000) / 2;
        return [d, 0, d, 0];
      case 'rightArrow' || 'leftArrow' || 'stripedRightArrow' || 'notchedRightArrow' || 'leftRightArrow':
        final t = h * adj('adj1', 50000) / 2;
        return [0, h / 2 - t, 0, h / 2 - t];
      case 'upArrow' || 'downArrow':
        final t = w * adj('adj1', 50000) / 2;
        return [w / 2 - t, 0, w / 2 - t, 0];
      case 'star5':
        return [w * 0.31, h * 0.38, w * 0.31, h * 0.2];
    }
    return null;
  }

  static List<PathOp> _roundRect(double w, double h, double r) {
    r = r.clamp(0, math.min(w, h) / 2);
    const k = 0.5523;
    return [
      PathOp.move(r, 0),
      PathOp.line(w - r, 0),
      PathOp.cubic([w - r + r * k, 0, w, r - r * k], w, r),
      PathOp.line(w, h - r),
      PathOp.cubic([w, h - r + r * k, w - r + r * k, h], w - r, h),
      PathOp.line(r, h),
      PathOp.cubic([r - r * k, h, 0, h - r + r * k], 0, h - r),
      PathOp.line(0, r),
      PathOp.cubic([0, r - r * k, r - r * k, 0], r, 0),
      const PathOp.close(),
    ];
  }

  /// Elliptical arc from [from] to [to] radians (clockwise on screen),
  /// starting with a move to its first point.
  static List<PathOp> _arc(double cx, double cy, double rx, double ry, double from, double to, {bool reverse = false}) {
    var sweep = to - from;
    if (reverse && sweep > 0) sweep -= 2 * math.pi;
    final steps = math.max(1, (sweep.abs() / (math.pi / 2)).ceil());
    final d = sweep / steps;
    final ops = <PathOp>[PathOp.move(cx + rx * math.cos(from), cy + ry * math.sin(from))];
    var a0 = from;
    for (var i = 0; i < steps; i++) {
      final a1 = a0 + d;
      final k = 4 / 3 * math.tan(d / 4);
      final x0 = cx + rx * math.cos(a0), y0 = cy + ry * math.sin(a0);
      final x1 = cx + rx * math.cos(a1), y1 = cy + ry * math.sin(a1);
      ops.add(PathOp.cubic(
          [x0 - k * rx * math.sin(a0), y0 + k * ry * math.cos(a0), x1 + k * rx * math.sin(a1), y1 - k * ry * math.cos(a1)], x1, y1));
      a0 = a1;
    }
    return ops;
  }

  static List<PathOp> _ellipse(double cx, double cy, double rx, double ry) {
    const k = 0.5523;
    return [
      PathOp.move(cx + rx, cy),
      PathOp.cubic([cx + rx, cy + ry * k, cx + rx * k, cy + ry], cx, cy + ry),
      PathOp.cubic([cx - rx * k, cy + ry, cx - rx, cy + ry * k], cx - rx, cy),
      PathOp.cubic([cx - rx, cy - ry * k, cx - rx * k, cy - ry], cx, cy - ry),
      PathOp.cubic([cx + rx * k, cy - ry, cx + rx, cy - ry * k], cx + rx, cy),
      const PathOp.close(),
    ];
  }

  /// Shape guides (avLst and gdLst): DrawingML formulas over the frame
  /// size in EMU.
  static Map<String, double> _guides(XmlElement geom, double w, double h) {
    final ss = math.min(w, h);
    final g = <String, double>{
      'w': w, 'h': h, 'l': 0, 't': 0, 'r': w, 'b': h, 'hc': w / 2, 'vc': h / 2, 'ss': ss, 'ls': math.max(w, h),
      'cd2': 10800000, 'cd4': 5400000, 'cd8': 2700000, '3cd4': 16200000, '3cd8': 8100000, '5cd8': 13500000, '7cd8': 18900000,
    };
    for (final n in const [2, 3, 4, 5, 6, 8, 10, 12, 16, 32]) {
      g['wd$n'] = w / n;
      g['hd$n'] = h / n;
      g['ssd$n'] = ss / n;
    }
    double v(String a) => double.tryParse(a) ?? g[a] ?? 0;
    double rad(double a) => a / 60000 * math.pi / 180;
    for (final list in [geom.child('avLst'), geom.child('gdLst')]) {
      for (final gd in list?.childrenNamed('gd') ?? const <XmlElement>[]) {
        final name = gd.attr('name');
        final f = (gd.attr('fmla') ?? '').trim().split(RegExp(r'\s+'));
        if (name == null || f.isEmpty) continue;
        double arg(int i) => i < f.length ? v(f[i]) : 0;
        final x = arg(1), y = arg(2), z = arg(3);
        g[name] = switch (f[0]) {
          'val' => x,
          '*/' => z == 0 ? 0 : x * y / z,
          '+-' => x + y - z,
          '+/' => z == 0 ? 0 : (x + y) / z,
          '?:' => x > 0 ? y : z,
          'abs' => x.abs(),
          'at2' => math.atan2(y, x) * 180 / math.pi * 60000,
          'cat2' => x * math.cos(math.atan2(z, y)),
          'sat2' => x * math.sin(math.atan2(z, y)),
          'cos' => x * math.cos(rad(y)),
          'sin' => x * math.sin(rad(y)),
          'tan' => x * math.tan(rad(y)),
          'max' => math.max(x, y),
          'min' => math.min(x, y),
          'mod' => math.sqrt(x * x + y * y + z * z),
          'pin' => y < x ? x : (y > z ? z : y),
          'sqrt' => math.sqrt(x.abs()),
          _ => 0,
        };
      }
    }
    return g;
  }

  List<SlidePath> _custom(XmlElement geom, double w, double h) {
    final out = <SlidePath>[];
    final guides = _guides(geom, w * _emu, h * _emu);
    double num(String? a) => a == null ? 0 : double.tryParse(a) ?? guides[a] ?? 0;
    for (final path in geom.child('pathLst')?.childrenNamed('path') ?? const <XmlElement>[]) {
      final pw = num(path.attr('w'));
      final ph = num(path.attr('h'));
      final sx = pw > 0 ? w / pw : 1 / _emu, sy = ph > 0 ? h / ph : 1 / _emu;
      final ops = <PathOp>[];
      var cx = 0.0, cy = 0.0;
      (double, double) pt(XmlElement p) => (num(p.attr('x')) * sx, num(p.attr('y')) * sy);
      for (final c in path.childElements) {
        final pts = c.childrenNamed('pt').map(pt).toList();
        switch (c.local) {
          case 'moveTo' when pts.isNotEmpty:
            ops.add(PathOp.move(pts[0].$1, pts[0].$2));
            (cx, cy) = pts[0];
          case 'lnTo' when pts.isNotEmpty:
            ops.add(PathOp.line(pts[0].$1, pts[0].$2));
            (cx, cy) = pts[0];
          case 'cubicBezTo' when pts.length >= 3:
            ops.add(PathOp.cubic([pts[0].$1, pts[0].$2, pts[1].$1, pts[1].$2], pts[2].$1, pts[2].$2));
            (cx, cy) = pts[2];
          case 'quadBezTo' when pts.length >= 2:
            final (qx, qy) = pts[0];
            final (ex, ey) = pts[1];
            ops.add(PathOp.cubic([cx + 2 / 3 * (qx - cx), cy + 2 / 3 * (qy - cy), ex + 2 / 3 * (qx - ex), ey + 2 / 3 * (qy - ey)], ex, ey));
            (cx, cy) = (ex, ey);
          case 'arcTo':
            final wr = num(c.attr('wR')) * sx;
            final hr = num(c.attr('hR')) * sy;
            final st = num(c.attr('stAng')) / 60000 * math.pi / 180;
            final sw = num(c.attr('swAng')) / 60000 * math.pi / 180;
            final ocx = cx - wr * math.cos(st), ocy = cy - hr * math.sin(st);
            final steps = math.max(1, (sw.abs() / (math.pi / 2)).ceil());
            final d = sw / steps;
            var a0 = st;
            for (var i = 0; i < steps; i++) {
              final a1 = a0 + d;
              final k = 4 / 3 * math.tan(d / 4);
              final x0 = ocx + wr * math.cos(a0), y0 = ocy + hr * math.sin(a0);
              final x1 = ocx + wr * math.cos(a1), y1 = ocy + hr * math.sin(a1);
              ops.add(PathOp.cubic([
                x0 - k * wr * math.sin(a0), y0 + k * hr * math.cos(a0),
                x1 + k * wr * math.sin(a1), y1 - k * hr * math.cos(a1),
              ], x1, y1));
              a0 = a1;
            }
            cx = ocx + wr * math.cos(st + sw);
            cy = ocy + hr * math.sin(st + sw);
          case 'close':
            ops.add(const PathOp.close());
        }
      }
      if (ops.isNotEmpty) {
        out.add(SlidePath(ops, filled: path.attr('fill') != 'none', stroked: path.attr('stroke') != 'false'));
      }
    }
    return out;
  }

  // -------------------------------------------------------- fills, lines

  /// (specified, fill): a fill element under [holder], or none.
  (bool, SlideFill?) _fill(XmlElement? holder, _Ctx c) {
    if (holder == null) return (false, null);
    for (final e in holder.childElements) {
      switch (e.local) {
        case 'noFill':
          return (true, null);
        case 'solidFill' || 'gradFill' || 'blipFill' || 'pattFill':
          return (true, _fillOf(e, c, null));
        case 'grpFill':
          return (false, null);
      }
    }
    return (false, null);
  }

  SlideFill? _fillOf(XmlElement e, _Ctx c, int? phClr) {
    switch (e.local) {
      case 'solidFill':
        final v = _color(e, c, phClr: phClr);
        return v == null ? null : SlideFill.solid(v);
      case 'gradFill':
        final stops = <(double, int)>[];
        for (final gs in e.child('gsLst')?.childrenNamed('gs') ?? const <XmlElement>[]) {
          final v = _color(gs, c, phClr: phClr);
          if (v != null) stops.add(((double.tryParse(gs.attr('pos') ?? '') ?? 0) / 100000, v));
        }
        if (stops.isEmpty) return null;
        stops.sort((a, b) => a.$1.compareTo(b.$1));
        if (stops.length == 1) return SlideFill.solid(stops.first.$2);
        final ang = (double.tryParse(e.child('lin')?.attr('ang') ?? '') ?? 5400000) / 60000;
        final path = e.child('path');
        if (path != null) {
          final r = path.child('fillToRect');
          double v(String a) => (double.tryParse(r?.attr(a) ?? '') ?? 50000) / 100000;
          // Stops run from the centre outwards.
          return SlideFill.gradient([for (final s in stops) s.$2], [for (final s in stops) s.$1], 0,
              radial: true, centerX: (v('l') + 1 - v('r')) / 2, centerY: (v('t') + 1 - v('b')) / 2);
        }
        return SlideFill.gradient([for (final s in stops) s.$2], [for (final s in stops) s.$1], ang);
      case 'blipFill':
        final b = _blip(e.child('blip'), c.part);
        return b == null ? null : SlideFill.image(b);
      case 'pattFill':
        final v = _color(e.child('fgClr'), c, phClr: phClr);
        return v == null ? null : SlideFill.solid(v);
    }
    return null;
  }

  static int _refIdx(XmlElement? ref) => int.tryParse(ref?.attr('idx') ?? '') ?? 0;

  SlideFill? _styleFill(XmlElement? ref, _Ctx c) {
    final idx = int.tryParse(ref?.attr('idx') ?? '') ?? 0;
    if (ref == null || idx == 0) return null;
    final ph = _color(ref, c);
    final list = c.theme.fills;
    if (idx - 1 < list.length) {
      final f = _fillOf(list[idx - 1], c, ph);
      if (f != null) return f;
    }
    return ph == null ? null : SlideFill.solid(ph);
  }

  (bool, SlideLine?) _line(XmlElement? ln, _Ctx c) {
    if (ln == null) return (false, null);
    final w = (double.tryParse(ln.attr('w') ?? '') ?? 9525) / _emu;
    for (final e in ln.childElements) {
      switch (e.local) {
        case 'noFill':
          return (true, null);
        case 'solidFill' || 'gradFill':
          final f = _fillOf(e, c, null);
          final color = f?.mainColor;
          return (true, color == null ? null : SlideLine(color, w, dashed: _dashed(ln)));
      }
    }
    return (false, null);
  }

  static bool _dashed(XmlElement ln) {
    final d = ln.child('prstDash')?.attr('val');
    return d != null && d != 'solid';
  }

  SlideLine? _styleLine(XmlElement? ref, XmlElement? ln, _Ctx c) {
    final idx = int.tryParse(ref?.attr('idx') ?? '') ?? 0;
    if (ref == null || idx == 0) return null;
    final color = _color(ref, c);
    if (color == null) return null;
    var w = 9525.0;
    if (idx - 1 < c.theme.lines.length) w = double.tryParse(c.theme.lines[idx - 1].attr('w') ?? '') ?? w;
    w = double.tryParse(ln?.attr('w') ?? '') ?? w;
    return SlideLine(color, w / _emu);
  }

  // --------------------------------------------------------------- colour

  static int? _baseColor(XmlElement? e) {
    if (e == null) return null;
    switch (e.local) {
      case 'srgbClr':
        final v = int.tryParse(e.attr('val') ?? '', radix: 16);
        return v == null ? null : 0xFF000000 | v;
      case 'sysClr':
        final v = int.tryParse(e.attr('lastClr') ?? '', radix: 16);
        if (v != null) return 0xFF000000 | v;
        return e.attr('val') == 'window' ? 0xFFFFFFFF : 0xFF000000;
      case 'prstClr':
        return _presetColors[e.attr('val')] ?? 0xFF000000;
      case 'scrgbClr':
        int ch(String a) => ((int.tryParse(e.attr(a) ?? '') ?? 0) / 100000 * 255).round().clamp(0, 255);
        return 0xFF000000 | (ch('r') << 16) | (ch('g') << 8) | ch('b');
      case 'hslClr':
        final h = (double.tryParse(e.attr('hue') ?? '') ?? 0) / 60000 / 360;
        final s = (double.tryParse(e.attr('sat') ?? '') ?? 0) / 100000;
        final l = (double.tryParse(e.attr('lum') ?? '') ?? 0) / 100000;
        return _fromHsl(h, s, l, 255);
    }
    return null;
  }

  static const _presetColors = {
    'black': 0xFF000000, 'white': 0xFFFFFFFF, 'red': 0xFFFF0000, 'green': 0xFF008000, 'blue': 0xFF0000FF,
    'yellow': 0xFFFFFF00, 'gray': 0xFF808080, 'grey': 0xFF808080, 'orange': 0xFFFFA500, 'darkBlue': 0xFF00008B,
    'darkRed': 0xFF8B0000, 'darkGreen': 0xFF006400, 'navy': 0xFF000080, 'silver': 0xFFC0C0C0, 'ltGray': 0xFFD3D3D3,
  };

  /// The colour inside [holder] (e.g. a solidFill), with its modifiers.
  int? _color(XmlElement? holder, _Ctx c, {int? phClr}) {
    if (holder == null) return null;
    for (final e in holder.childElements) {
      int? base;
      if (e.local == 'schemeClr') {
        var name = e.attr('val') ?? '';
        if (name == 'phClr') {
          base = phClr;
        } else {
          name = c.clrMap[name] ?? switch (name) {
            'bg1' => 'lt1', 'tx1' => 'dk1', 'bg2' => 'lt2', 'tx2' => 'dk2', _ => name,
          };
          base = c.theme.colors[name];
        }
      } else {
        base = _baseColor(e);
      }
      if (base == null) {
        if (const {'srgbClr', 'schemeClr', 'sysClr', 'prstClr', 'scrgbClr', 'hslClr'}.contains(e.local)) return null;
        continue;
      }
      return _modify(base, e);
    }
    return null;
  }

  static int _modify(int argb, XmlElement e) {
    var r = (argb >> 16 & 0xFF) / 255, g = (argb >> 8 & 0xFF) / 255, b = (argb & 0xFF) / 255;
    var alpha = 1.0;
    for (final m in e.childElements) {
      final v = (double.tryParse(m.attr('val') ?? '') ?? 100000) / 100000;
      switch (m.local) {
        case 'alpha':
          alpha = v;
        // Tint and shade work on linear light, as PowerPoint does.
        case 'tint':
          r = _gamma(1 - (1 - _linear(r)) * v);
          g = _gamma(1 - (1 - _linear(g)) * v);
          b = _gamma(1 - (1 - _linear(b)) * v);
        case 'shade':
          r = _gamma(_linear(r) * v);
          g = _gamma(_linear(g) * v);
          b = _gamma(_linear(b) * v);
        case 'lumMod' || 'lumOff' || 'satMod':
          final (h, s, l) = _toHsl(r, g, b);
          final (nh, ns, nl) = switch (m.local) {
            'lumMod' => (h, s, l * v),
            'lumOff' => (h, s, l + v),
            _ => (h, (s * v).clamp(0.0, 1.0), l),
          };
          final c = _fromHsl(nh, ns, nl.clamp(0.0, 1.0), 255);
          r = (c >> 16 & 0xFF) / 255;
          g = (c >> 8 & 0xFF) / 255;
          b = (c & 0xFF) / 255;
      }
    }
    int ch(double x) => (x.clamp(0.0, 1.0) * 255).round();
    return (ch(alpha) << 24) | (ch(r) << 16) | (ch(g) << 8) | ch(b);
  }

  static double _linear(double c) => c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  static double _gamma(double c) {
    c = c.clamp(0.0, 1.0);
    return c <= 0.0031308 ? c * 12.92 : 1.055 * math.pow(c, 1 / 2.4) - 0.055;
  }

  static (double, double, double) _toHsl(double r, double g, double b) {
    final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
    final l = (mx + mn) / 2;
    if (mx == mn) return (0, 0, l);
    final d = mx - mn;
    final s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
    double h;
    if (mx == r) {
      h = (g - b) / d + (g < b ? 6 : 0);
    } else if (mx == g) {
      h = (b - r) / d + 2;
    } else {
      h = (r - g) / d + 4;
    }
    return (h / 6, s, l);
  }

  static int _fromHsl(double h, double s, double l, int a) {
    double hue(double p, double q, double t) {
      if (t < 0) t += 1;
      if (t > 1) t -= 1;
      if (t < 1 / 6) return p + (q - p) * 6 * t;
      if (t < 1 / 2) return q;
      if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
      return p;
    }

    double r, g, b;
    if (s == 0) {
      r = g = b = l;
    } else {
      final q = l < 0.5 ? l * (1 + s) : l + s - l * s;
      final p = 2 * l - q;
      r = hue(p, q, h + 1 / 3);
      g = hue(p, q, h);
      b = hue(p, q, h - 1 / 3);
    }
    int ch(double x) => (x.clamp(0.0, 1.0) * 255).round();
    return (a << 24) | (ch(r) << 16) | (ch(g) << 8) | ch(b);
  }

  // ----------------------------------------------------------------- text

  /// The master text style list for a placeholder kind.
  XmlElement? _masterStyle(_Ctx c, XmlElement? ph) {
    final styles = c.master.part.root.child('txStyles');
    if (ph == null) return null;
    return switch (_phType(ph)) {
      'title' || 'ctrTitle' => styles?.child('titleStyle'),
      'body' || 'subTitle' || 'obj' => styles?.child('bodyStyle'),
      _ => styles?.child('otherStyle'),
    };
  }

  static XmlElement? _lvl(XmlElement? list, int level) =>
      list?.child('lvl${level + 1}pPr') ?? (level == 0 ? list?.child('defPPr') : null);

  SlideText _text(XmlElement txBody, _Ctx c,
      {XmlElement? ph, List<XmlElement> inherited = const [], int? fontColor, List<XmlElement> extraLists = const []}) {
    final lists = <XmlElement?>[
      txBody.child('lstStyle'),
      for (final f in inherited) f.child('txBody')?.child('lstStyle'),
    ];
    final tail = <XmlElement?>[
      ...extraLists,
      if (ph != null) _masterStyle(c, ph) else defaultText,
      if (ph == null) c.master.part.root.child('txStyles')?.child('otherStyle'),
    ];
    final bodies = [txBody.child('bodyPr'), for (final f in inherited) f.child('txBody')?.child('bodyPr')];
    String? body(String a) {
      for (final b in bodies) {
        final v = b?.attr(a);
        if (v != null) return v;
      }
      return null;
    }

    double inset(String a, double def) => (double.tryParse(body(a) ?? '') ?? def) / _emu;
    final autofit = txBody.child('bodyPr')?.child('normAutofit');
    final scale = (double.tryParse(autofit?.attr('fontScale') ?? '') ?? 100000) / 100000;
    final spacingCut = (double.tryParse(autofit?.attr('lnSpcReduction') ?? '') ?? 0) / 100000;

    final counters = <int, int>{};
    final paragraphs = <SlideParagraph>[];
    for (final p in txBody.childrenNamed('p')) {
      final pPr = p.child('pPr');
      final level = (int.tryParse(pPr?.attr('lvl') ?? '0') ?? 0).clamp(0, 8);
      final own = <XmlElement?>[pPr, for (final l in lists) _lvl(l, level)].whereType<XmlElement>().toList();
      final rest = <XmlElement?>[for (final l in tail) _lvl(l, level)].whereType<XmlElement>().toList();
      final chain = [...own, ...rest];
      String? pa(String a) {
        for (final e in chain) {
          final v = e.attr(a);
          if (v != null) return v;
        }
        return null;
      }

      XmlElement? pc(String name) {
        for (final e in chain) {
          final v = e.child(name);
          if (v != null) return v;
        }
        return null;
      }

      // Run properties: own, then each level's defaults. The shape style's
      // font colour stands before the master and presentation defaults.
      final defs = [for (final e in chain) e.child('defRPr')];
      final ownDefs = [for (final e in own) e.child('defRPr')];
      final restDefs = [for (final e in rest) e.child('defRPr')];
      int? colorIn(Iterable<XmlElement?> list) {
        for (final e in list) {
          final f = e?.child('solidFill') ?? e?.child('gradFill');
          if (f != null) return _fillOf(f, c, null)?.mainColor;
        }
        return null;
      }

      SlideRun run(String text, XmlElement? rPr) {
        final rChain = [rPr, ...defs].whereType<XmlElement>().toList();
        String? ra(String a) {
          for (final e in rChain) {
            final v = e.attr(a);
            if (v != null) return v;
          }
          return null;
        }

        final link = rPr?.child('hlinkClick') != null;
        final color = (link ? c.theme.colors['hlink'] : null) ??
            colorIn([rPr, ...ownDefs]) ??
            fontColor ??
            colorIn(restDefs) ??
            c.theme.colors[c.clrMap['tx1'] ?? 'dk1'] ??
            0xFF000000;
        var font = '';
        for (final e in rChain) {
          final t = e.child('latin')?.attr('typeface');
          if (t != null && t.isNotEmpty) {
            font = t;
            break;
          }
        }
        if (font == '+mj-lt') font = c.theme.majorFont;
        if (font == '+mn-lt' || font.isEmpty) font = font.isEmpty && ph != null && _phType(ph).contains('itle') ? c.theme.majorFont : c.theme.minorFont;
        bool on(String? v) => v == '1' || v == 'true';
        final size = (double.tryParse(ra('sz') ?? '') ?? 1800) / 100 * scale;
        final cap = ra('cap');
        return SlideRun(cap == 'all' ? text.toUpperCase() : text,
            size: size,
            color: color,
            bold: on(ra('b')),
            italic: on(ra('i')),
            underline: link || (ra('u') ?? 'none') != 'none',
            strike: (ra('strike') ?? 'noStrike') != 'noStrike',
            baseline: (double.tryParse(ra('baseline') ?? '') ?? 0) / 100000,
            font: font.toLowerCase());
      }

      final runs = <SlideRun>[];
      for (final r in p.childElements) {
        switch (r.local) {
          case 'r':
            runs.add(run(r.child('t')?.innerText ?? '', r.child('rPr')));
          case 'fld':
            final t = r.attr('type') == 'slidenum' ? '$_slideNumber' : (r.child('t')?.innerText ?? '');
            runs.add(run(t, r.child('rPr')));
          case 'br':
            runs.add(run('\n', r.child('rPr')));
        }
      }
      final emptySize = run('', p.child('endParaRPr')).size;
      final hasText = runs.any((r) => r.text.trim().isNotEmpty);

      // Bullet.
      String? bullet;
      int? bulletColor;
      var bulletScale = 1.0;
      if (hasText) {
        for (final e in chain) {
          final none = e.child('buNone'), ch = e.child('buChar'), auto = e.child('buAutoNum'), blip = e.child('buBlip');
          if (none != null) break;
          if (ch != null) {
            bullet = _bulletChar(ch.attr('char') ?? '•', pc('buFont')?.attr('typeface'));
            break;
          }
          if (auto != null) {
            final n = (counters[level] ?? (int.tryParse(auto.attr('startAt') ?? '1') ?? 1) - 1) + 1;
            counters[level] = n;
            bullet = _autoNumber(auto.attr('type') ?? 'arabicPeriod', n);
            break;
          }
          if (blip != null) {
            bullet = '•';
            break;
          }
        }
        if (bullet == null) counters.remove(level);
        counters.removeWhere((k, _) => k > level);
        final bc = pc('buClr');
        if (bc != null) bulletColor = _color(bc, c);
        final bs = pc('buSzPct');
        if (bs != null) bulletScale = ((double.tryParse(bs.attr('val') ?? '') ?? 100000) / 100000).clamp(0.25, 4.0);
      }

      double spacing(String name, double size) {
        final s = pc(name);
        final pct = s?.child('spcPct')?.attr('val');
        if (pct != null) return (double.tryParse(pct) ?? 0) / 100000 * size * 1.2;
        final pts = s?.child('spcPts')?.attr('val');
        if (pts != null) return (double.tryParse(pts) ?? 0) / 100 * scale;
        return 0;
      }

      final mainSize = runs.isEmpty ? emptySize : runs.map((r) => r.size).reduce(math.max);
      var lineSpacing = 1.0;
      final ln = pc('lnSpc');
      final lnPct = ln?.child('spcPct')?.attr('val');
      final lnPts = ln?.child('spcPts')?.attr('val');
      if (lnPct != null) lineSpacing = (double.tryParse(lnPct) ?? 100000) / 100000;
      if (lnPts != null && mainSize > 0) lineSpacing = (double.tryParse(lnPts) ?? 0) / 100 / (mainSize * 1.2);
      lineSpacing = math.max(0.5, lineSpacing - spacingCut);

      paragraphs.add(SlideParagraph(runs,
          align: switch (pa('algn')) {
            'ctr' => SlideAlign.center,
            'r' => SlideAlign.right,
            'just' || 'dist' || 'justLow' || 'thaiDist' => SlideAlign.justify,
            _ => SlideAlign.left,
          },
          marginLeft: (double.tryParse(pa('marL') ?? '') ?? 0) / _emu,
          indent: (double.tryParse(pa('indent') ?? '') ?? 0) / _emu,
          bullet: bullet,
          bulletColor: bulletColor,
          bulletScale: bulletScale,
          spaceBefore: paragraphs.isEmpty ? 0 : spacing('spcBef', mainSize),
          spaceAfter: spacing('spcAft', mainSize),
          lineSpacing: lineSpacing,
          emptySize: emptySize));
    }
    return SlideText(paragraphs,
        insets: [inset('lIns', 91440), inset('tIns', 45720), inset('rIns', 91440), inset('bIns', 45720)],
        anchor: switch (body('anchor')) {
          'ctr' => SlideAnchor.middle,
          'b' => SlideAnchor.bottom,
          _ => SlideAnchor.top,
        },
        anchorCenter: body('anchorCtr') == '1',
        wrap: body('wrap') != 'none');
  }

  /// Symbol-font bullets mapped to characters every font has.
  static String _bulletChar(String ch, String? font) {
    final f = (font ?? '').toLowerCase();
    if (f.contains('wingdings') || f.contains('symbol')) {
      return switch (ch) {
        'l' => '●',
        'n' => '■',
        '§' || 'q' => '▪',
        'ü' => '›',
        'Ø' || 'è' || 'à' => '›',
        'o' => '○',
        '–' => '–',
        _ => '•',
      };
    }
    if (ch.isEmpty || ch.codeUnitAt(0) >= 0xF000) return '•';
    return ch;
  }

  static String _autoNumber(String type, int n) {
    String roman(int v) {
      const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
      const syms = ['M', 'CM', 'D', 'CD', 'C', 'XC', 'L', 'XL', 'X', 'IX', 'V', 'IV', 'I'];
      final b = StringBuffer();
      for (var i = 0; i < vals.length; i++) {
        while (v >= vals[i]) {
          b.write(syms[i]);
          v -= vals[i];
        }
      }
      return b.toString();
    }

    String alpha(int v) => String.fromCharCode(97 + (v - 1) % 26);
    final body = switch (type) {
      final t when t.startsWith('alphaLc') => alpha(n),
      final t when t.startsWith('alphaUc') => alpha(n).toUpperCase(),
      final t when t.startsWith('romanLc') => roman(n).toLowerCase(),
      final t when t.startsWith('romanUc') => roman(n),
      _ => '$n',
    };
    if (type.endsWith('ParenBoth')) return '($body)';
    if (type.endsWith('ParenR')) return '$body)';
    if (type.endsWith('Plain')) return body;
    return '$body.';
  }

  // ---------------------------------------------------------------- table

  static const _defaultTableStyle = '{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}';

  /// "Medium Style 2 - Accent 1", PowerPoint's default table style, which
  /// presentations reference without defining it.
  static final _medium2 = XmlDocument.parse('''
<a:tblStyle xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" styleId="$_defaultTableStyle">
<a:wholeTbl><a:tcTxStyle><a:schemeClr val="dk1"/></a:tcTxStyle><a:tcStyle><a:tcBdr>
<a:left><a:ln w="12700"><a:solidFill><a:schemeClr val="lt1"/></a:solidFill></a:ln></a:left>
<a:right><a:ln w="12700"><a:solidFill><a:schemeClr val="lt1"/></a:solidFill></a:ln></a:right>
<a:top><a:ln w="12700"><a:solidFill><a:schemeClr val="lt1"/></a:solidFill></a:ln></a:top>
<a:bottom><a:ln w="12700"><a:solidFill><a:schemeClr val="lt1"/></a:solidFill></a:ln></a:bottom>
<a:insideH><a:ln w="12700"><a:solidFill><a:schemeClr val="lt1"/></a:solidFill></a:ln></a:insideH>
<a:insideV><a:ln w="12700"><a:solidFill><a:schemeClr val="lt1"/></a:solidFill></a:ln></a:insideV>
</a:tcBdr><a:fill><a:solidFill><a:schemeClr val="accent1"><a:tint val="20000"/></a:schemeClr></a:solidFill></a:fill></a:tcStyle></a:wholeTbl>
<a:band1H><a:tcStyle><a:fill><a:solidFill><a:schemeClr val="accent1"><a:tint val="40000"/></a:schemeClr></a:solidFill></a:fill></a:tcStyle></a:band1H>
<a:band1V><a:tcStyle><a:fill><a:solidFill><a:schemeClr val="accent1"><a:tint val="40000"/></a:schemeClr></a:solidFill></a:fill></a:tcStyle></a:band1V>
<a:lastCol><a:tcTxStyle b="on"><a:schemeClr val="lt1"/></a:tcTxStyle><a:tcStyle><a:fill><a:solidFill><a:schemeClr val="accent1"/></a:solidFill></a:fill></a:tcStyle></a:lastCol>
<a:firstCol><a:tcTxStyle b="on"><a:schemeClr val="lt1"/></a:tcTxStyle><a:tcStyle><a:fill><a:solidFill><a:schemeClr val="accent1"/></a:solidFill></a:fill></a:tcStyle></a:firstCol>
<a:lastRow><a:tcTxStyle b="on"><a:schemeClr val="lt1"/></a:tcTxStyle><a:tcStyle><a:fill><a:solidFill><a:schemeClr val="accent1"/></a:solidFill></a:fill></a:tcStyle></a:lastRow>
<a:firstRow><a:tcTxStyle b="on"><a:schemeClr val="lt1"/></a:tcTxStyle><a:tcStyle><a:tcBdr><a:bottom><a:ln w="38100"><a:solidFill><a:schemeClr val="lt1"/></a:solidFill></a:ln></a:bottom></a:tcBdr><a:fill><a:solidFill><a:schemeClr val="accent1"/></a:solidFill></a:fill></a:tcStyle></a:firstRow>
</a:tblStyle>''').rootElement;

  SlideTable _table(XmlElement tbl, SlideBox box, _Ctx c) {
    final cols = [
      for (final g in tbl.child('tblGrid')?.childrenNamed('gridCol') ?? const <XmlElement>[])
        (double.tryParse(g.attr('w') ?? '') ?? 0) / _emu
    ];
    final trs = tbl.childrenNamed('tr').toList();
    final rows = [for (final tr in trs) (double.tryParse(tr.attr('h') ?? '') ?? 0) / _emu];
    final tblPr = tbl.child('tblPr');
    bool flag(String a) => tblPr?.attr(a) == '1';
    final styleId = tblPr?.child('tableStyleId')?.innerText.trim();
    final style = styleId == null
        ? (tblPr == null ? null : _medium2)
        : (_tableStyles[styleId] ?? (styleId == _defaultTableStyle ? _medium2 : null));

    final cells = <List<SlideTableCell>>[];
    for (final (ri, tr) in trs.indexed) {
      final row = <SlideTableCell>[];
      final tcs = tr.childrenNamed('tc').toList();
      for (final (ci, tc) in tcs.indexed) {
        // Style parts, weakest first.
        final parts = <XmlElement>[
          if (style?.child('wholeTbl') != null) style!.child('wholeTbl')!,
          if (flag('bandRow') && style != null)
            if (style.child((ri - (flag('firstRow') ? 1 : 0)).isEven ? 'band1H' : 'band2H') case final p?)
              if (!(flag('firstRow') && ri == 0)) p,
          if (flag('bandCol') && style != null)
            ?style.child((ci - (flag('firstCol') ? 1 : 0)).isEven ? 'band1V' : 'band2V'),
          if (flag('lastCol') && ci == tcs.length - 1 && style?.child('lastCol') != null) style!.child('lastCol')!,
          if (flag('firstCol') && ci == 0 && style?.child('firstCol') != null) style!.child('firstCol')!,
          if (flag('lastRow') && ri == trs.length - 1 && style?.child('lastRow') != null) style!.child('lastRow')!,
          if (flag('firstRow') && ri == 0 && style?.child('firstRow') != null) style!.child('firstRow')!,
        ];
        SlideFill? fill;
        int? textColor;
        var bold = false;
        final borders = <SlideLine?>[null, null, null, null];
        for (final part in parts) {
          final ts = part.child('tcTxStyle');
          if (ts != null) {
            textColor = _color(ts, c) ?? _color(ts.child('fontRef'), c) ?? textColor;
            if (ts.attr('b') == 'on') bold = true;
            if (ts.attr('b') == 'off') bold = false;
          }
          final st = part.child('tcStyle');
          final f = st?.child('fill');
          if (f != null) {
            final (set, v) = _fill(f, c);
            if (set) fill = v;
          }
          final ref = st?.child('fillRef');
          if (ref != null) fill = _styleFill(ref, c);
          final bdr = st?.child('tcBdr');
          if (bdr != null) {
            for (final (i, side) in const ['left', 'top', 'right', 'bottom'].indexed) {
              final inner = (i == 0 && ci > 0) || (i == 2 && ci < tcs.length - 1)
                  ? 'insideV'
                  : (i == 1 && ri > 0) || (i == 3 && ri < trs.length - 1)
                      ? 'insideH'
                      : side;
              final ln = bdr.child(inner)?.child('ln');
              if (ln != null) borders[i] = _line(ln, c).$2;
            }
          }
        }
        final tcPr = tc.child('tcPr');
        final (fillSet, own) = _fill(tcPr, c);
        if (fillSet) fill = own;
        for (final (i, n) in const ['lnL', 'lnT', 'lnR', 'lnB'].indexed) {
          final (set, l) = _line(tcPr?.child(n), c);
          if (set) borders[i] = l;
        }
        final txBody = tc.child('txBody');
        var text = txBody == null ? const SlideText([]) : _text(txBody, c, fontColor: textColor);
        if (bold) {
          text = SlideText([
            for (final p in text.paragraphs)
              SlideParagraph([
                for (final r in p.runs)
                  SlideRun(r.text, size: r.size, color: r.color, bold: true, italic: r.italic, underline: r.underline, font: r.font)
              ], align: p.align, marginLeft: p.marginLeft, bullet: p.bullet, emptySize: p.emptySize, lineSpacing: p.lineSpacing)
          ]);
        }
        double m(String a, double def) => (double.tryParse(tcPr?.attr(a) ?? '') ?? def) / _emu;
        text = SlideText(text.paragraphs,
            insets: [m('marL', 91440), m('marT', 45720), m('marR', 91440), m('marB', 45720)],
            anchor: switch (tcPr?.attr('anchor')) {
              'ctr' => SlideAnchor.middle,
              'b' => SlideAnchor.bottom,
              _ => SlideAnchor.top,
            });
        row.add(SlideTableCell(text,
            fill: fill,
            colSpan: int.tryParse(tc.attr('gridSpan') ?? '1') ?? 1,
            rowSpan: int.tryParse(tc.attr('rowSpan') ?? '1') ?? 1,
            covered: tc.attr('hMerge') == '1' || tc.attr('vMerge') == '1',
            borders: borders));
      }
      cells.add(row);
    }
    // Columns fill the frame when the grid is missing.
    final colList = cols.isEmpty ? [for (var i = 0; i < (cells.firstOrNull?.length ?? 1); i++) box.w / (cells.firstOrNull?.length ?? 1)] : cols;
    return SlideTable(box, colList, rows, cells);
  }
}
