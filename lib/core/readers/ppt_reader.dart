/// Reads PowerPoint 97-2003 (.ppt) files: slide titles, text and speaker
/// notes. Layout, pictures and styles need LibreOffice.
library;

import 'dart:typed_data';

import '../doc_model.dart';
import '../util.dart';
import 'cfb.dart';

class PptReader {
  DocModel read(Uint8List bytes, String title) {
    final cf = CompoundFile(bytes);
    if (cf.encrypted) throw ConversionException('Password protected PowerPoint files are not supported.');
    final doc = cf.stream('PowerPoint Document');
    if (doc == null) throw ConversionException('Not a PowerPoint 97-2003 file.');
    final p = _Ppt(doc, cf.stream('Current User'));
    final slides = p.slides();
    if (slides.isEmpty) throw legacyError('No slides could be read from this PowerPoint file.');
    return DocModel(title: title, sections: slides);
  }
}

class _Rec {
  _Rec(this.type, this.instance, this.isContainer, this.start, this.end);
  final int type;
  final int instance;
  final bool isContainer;

  /// Offsets of the record body.
  final int start;
  final int end;
}

const _slideListWithText = 0x0FF0;
const _slidePersistAtom = 0x03F3;
const _textHeaderAtom = 0x0F9F;
const _textCharsAtom = 0x0FA0;
const _textBytesAtom = 0x0FA8;
const _styleTextPropAtom = 0x0FA1;
const _outlineTextRefAtom = 0x0F9E;
const _clientTextbox = 0xF00D;
const _clientData = 0xF011;
const _spContainer = 0xF004;
const _placeholderAtom = 0x0BC3;
const _slideContainer = 0x03EE;
const _notesContainer = 0x03F0;
const _slideAtom = 0x03EF;
const _documentContainer = 0x03E8;

class _Text {
  _Text(this.type, this.text);
  final int type;
  final String text;
  bool get isTitle => type == 0 || type == 6;

  /// Per paragraph: whether it has a bullet (null: from the master) and
  /// its indent level.
  List<(bool?, int)> paras = const [];
}

class _Ppt {
  _Ppt(this.s, Uint8List? currentUser) : d = ByteData.sublistView(s) {
    _readPersist(currentUser);
  }

  final Uint8List s;
  final ByteData d;
  final persist = <int, int>{};
  int? docOffset;

  _Rec? recAt(int o) {
    if (o < 0 || o + 8 > s.length) return null;
    final vi = d.getUint16(o, Endian.little);
    final len = d.getUint32(o + 4, Endian.little);
    final end = o + 8 + len;
    if (end > s.length) return null;
    return _Rec(d.getUint16(o + 2, Endian.little), vi >> 4, (vi & 0xF) == 0xF, o + 8, end);
  }

  List<_Rec> children(_Rec r) {
    final out = <_Rec>[];
    var o = r.start;
    while (o + 8 <= r.end) {
      final c = recAt(o);
      if (c == null) break;
      out.add(c);
      o = c.end;
    }
    return out;
  }

  /// Depth-first walk of a container.
  Iterable<_Rec> walk(_Rec r) sync* {
    for (final c in children(r)) {
      yield c;
      if (c.isContainer) yield* walk(c);
    }
  }

  /// The persist directory maps object ids to stream offsets; it is found
  /// through the "Current User" stream and the chain of edits.
  void _readPersist(Uint8List? currentUser) {
    if (currentUser == null || currentUser.length < 20) return;
    var edit = ByteData.sublistView(currentUser).getUint32(16, Endian.little);
    var guard = 0;
    while (edit > 0 && edit + 32 <= s.length && guard++ < 1000) {
      final r = recAt(edit);
      if (r == null || r.type != 0x0FF5) break;
      final lastEdit = d.getUint32(r.start + 8, Endian.little);
      final dirOffset = d.getUint32(r.start + 12, Endian.little);
      final docRef = d.getUint32(r.start + 16, Endian.little);
      final dir = recAt(dirOffset);
      if (dir != null && dir.type == 0x1772) {
        var o = dir.start;
        while (o + 4 <= dir.end) {
          final v = d.getUint32(o, Endian.little);
          final id = v & 0xFFFFF, count = v >> 20;
          o += 4;
          for (var k = 0; k < count && o + 4 <= dir.end; k++, o += 4) {
            persist.putIfAbsent(id + k, () => d.getUint32(o, Endian.little));
          }
        }
      }
      docOffset ??= persist[docRef];
      if (lastEdit == 0 || lastEdit == edit) break;
      edit = lastEdit;
    }
  }

  String _chars(_Rec r) {
    if (r.type == _textCharsAtom) {
      return String.fromCharCodes([
        for (var i = r.start; i + 1 < r.end; i += 2) d.getUint16(i, Endian.little)
      ]);
    }
    return String.fromCharCodes(s.sublist(r.start, r.end));
  }

  /// Texts of a SlideListWithText run: per slide persist id, in order.
  Map<int, (int slideId, List<_Text> texts)> _listTexts(_Rec list) {
    final out = <int, (int, List<_Text>)>{};
    List<_Text>? current;
    var type = 1;
    for (final c in children(list)) {
      if (c.type == _slidePersistAtom && c.end - c.start >= 16) {
        current = [];
        out[d.getUint32(c.start, Endian.little)] = (d.getUint32(c.start + 12, Endian.little), current);
      } else if (c.type == _textHeaderAtom && c.end - c.start >= 4) {
        type = d.getUint32(c.start, Endian.little);
      } else if ((c.type == _textCharsAtom || c.type == _textBytesAtom) && current != null) {
        current.add(_Text(type, _chars(c)));
      } else if (c.type == _styleTextPropAtom && current != null && current.isNotEmpty) {
        current.last.paras = _paraStyles(c, current.last.text);
      }
    }
    return out;
  }

  /// Texts of the shapes on one slide or notes page, in drawing order.
  /// A shape's placeholder (title, body, subtitle) decides its role when
  /// the text itself does not say.
  List<_Text> _shapeTexts(_Rec container, List<_Text> listed) {
    final out = <_Text>[];
    for (final shape in walk(container).where((r) => r.type == _spContainer)) {
      final kids = children(shape);
      int? placeholder;
      for (final data in kids.where((k) => k.type == _clientData)) {
        for (final c in walk(data).where((c) => c.type == _placeholderAtom && c.end - c.start >= 5)) {
          placeholder = s[c.start + 4];
        }
      }
      final box = kids.where((k) => k.type == _clientTextbox).firstOrNull;
      if (box == null) continue;
      int? type;
      for (final c in walk(box)) {
        if (c.type == _textHeaderAtom && c.end - c.start >= 4) {
          type = d.getUint32(c.start, Endian.little);
        } else if (c.type == _textCharsAtom || c.type == _textBytesAtom) {
          out.add(_Text(_roleOf(type, placeholder), _chars(c)));
        } else if (c.type == _styleTextPropAtom && out.isNotEmpty) {
          out.last.paras = _paraStyles(c, out.last.text);
        } else if (c.type == _outlineTextRefAtom && c.end - c.start >= 4) {
          final i = d.getInt32(c.start, Endian.little);
          if (i >= 0 && i < listed.length) out.add(listed[i]);
        }
      }
    }
    // Placeholder text kept only in the list (no reference in the shapes).
    for (final t in listed) {
      if (!out.contains(t)) out.add(t);
    }
    return out;
  }

  /// Paragraph runs of a StyleTextPropAtom: bullet flag and indent level
  /// for each paragraph of [text].
  List<(bool?, int)> _paraStyles(_Rec r, String text) {
    final length = text.length;
    final out = <(bool?, int)>[];
    var o = r.start;
    var covered = 0;
    try {
      while (covered <= length && o + 10 <= r.end) {
        final count = d.getUint32(o, Endian.little);
        final level = d.getUint16(o + 4, Endian.little);
        final mask = d.getUint32(o + 6, Endian.little);
        o += 10;
        bool? bullet;
        if (mask & 0xF != 0) {
          if (mask & 1 != 0) bullet = d.getUint16(o, Endian.little) & 1 != 0;
          o += 2;
        }
        for (final (bit, size) in const [(7, 2), (4, 2), (6, 2), (5, 4), (11, 2), (12, 2), (13, 2), (14, 2), (8, 2), (10, 2), (15, 2)]) {
          if (mask & (1 << bit) != 0) o += size;
        }
        if (mask & (1 << 20) != 0) o += 2 + d.getUint16(o, Endian.little) * 4;
        if (mask & (1 << 16) != 0) o += 2;
        if (mask & (7 << 17) != 0) o += 2;
        if (mask & (1 << 21) != 0) o += 2;
        if (o > r.end || count == 0) break;
        // One entry per paragraph the run covers.
        for (var i = covered; i < covered + count && i <= length; i++) {
          if (i == 0 || text.codeUnitAt(i - 1) == 13) out.add((bullet, level));
        }
        covered += count;
      }
    } on RangeError {
      return out;
    }
    return out;
  }

  /// Text type from the text header, or from the placeholder kind when the
  /// header says "other" (as LibreOffice writes it).
  static int _roleOf(int? textType, int? placeholder) {
    if (textType != null && textType != 4) return textType;
    return switch (placeholder) {
      0x01 || 0x0D || 0x11 => 0, // title, vertical title
      0x0F => 6, // centred title
      0x02 || 0x0E || 0x12 => 1, // body, vertical body
      0x10 => 5, // subtitle
      0x0C => 2, // notes body
      _ => textType ?? 4,
    };
  }

  List<DocSection> slides() {
    final docRec = docOffset == null ? null : recAt(docOffset!);
    final doc = docRec != null && docRec.type == _documentContainer
        ? docRec
        : _topLevel().where((r) => r.type == _documentContainer).firstOrNull;

    final slideList = <int, (int, List<_Text>)>{};
    final notesList = <int, (int, List<_Text>)>{};
    if (doc != null) {
      for (final c in children(doc).where((c) => c.type == _slideListWithText)) {
        if (c.instance == 0) slideList.addAll(_listTexts(c));
        if (c.instance == 2) notesList.addAll(_listTexts(c));
      }
    }
    // Notes pages by the id of the slide they belong to.
    final notesById = <int, _Rec>{};
    for (final MapEntry(key: ref, value: (id, _)) in notesList.entries) {
      final r = recAt(persist[ref] ?? -1);
      if (r != null && r.type == _notesContainer) notesById[id] = r;
    }

    final out = <DocSection>[];
    List<_Rec> containers;
    List<List<_Text>> listed;
    if (slideList.isNotEmpty && slideList.keys.every((k) => persist.containsKey(k))) {
      containers = [];
      listed = [];
      for (final MapEntry(key: ref, value: (_, texts)) in slideList.entries) {
        final r = recAt(persist[ref]!);
        if (r != null && r.type == _slideContainer) {
          containers.add(r);
          listed.add(texts);
        }
      }
    } else {
      // No usable directory: slides in stream order.
      containers = _topLevel().where((r) => r.type == _slideContainer).toList();
      listed = List.generate(containers.length, (_) => const <_Text>[]);
    }

    for (final (i, slide) in containers.indexed) {
      final texts = _shapeTexts(slide, listed[i]);
      String? notes;
      final atom = children(slide).where((c) => c.type == _slideAtom).firstOrNull;
      if (atom != null && atom.end - atom.start >= 20) {
        final notesId = d.getUint32(atom.start + 16, Endian.little);
        final page = notesById[notesId];
        if (page != null) {
          notes = _shapeTexts(page, const [])
              .where((t) => t.type == 2 || t.type == 1 || t.type == 4)
              .expand((t) => _clean(t.text).split('\r'))
              // "*" is the slide number field of the notes page.
              .where((t) => t.trim().isNotEmpty && t.trim() != '*')
              .join('\n');
        }
      }
      out.add(_section(texts, i + 1, notes));
    }
    return out;
  }

  Iterable<_Rec> _topLevel() sync* {
    var o = 0;
    while (o + 8 <= s.length) {
      final r = recAt(o);
      if (r == null) break;
      yield r;
      o = r.end;
    }
  }

  static String _clean(String t) => t.replaceAll('\u000B', '\n').replaceAll(RegExp(r'[\u0000-\u0008\u000E-\u001F]'), '');

  DocSection _section(List<_Text> texts, int number, String? notes) {
    var title = '';
    final blocks = <DocBlock>[];
    // Without a title placeholder, a first short one-line text is the title.
    if (!texts.any((t) => t.isTitle) && texts.length > 1) {
      final first = _clean(texts.first.text).trim();
      if (first.isNotEmpty && !first.contains('\r') && first.length <= 120) {
        title = first;
        texts = texts.sublist(1);
      }
    }
    for (final t in texts) {
      final all = _clean(t.text).split('\r');
      final paras = [
        for (final (i, p) in all.indexed)
          if (p.trim().isNotEmpty) (p.trimRight(), i < t.paras.length ? t.paras[i] : (null, 0)),
      ];
      if (paras.isEmpty) continue;
      if (t.isTitle && title.isEmpty) {
        title = paras.map((p) => p.$1).join(' ');
        continue;
      }
      for (final (p, (bullet, level)) in paras) {
        // Body placeholders are bulleted unless the paragraph says
        // otherwise; other text boxes are paragraphs unless bulleted.
        final body = t.type == 1 || t.type == 7 || t.type == 8;
        if (bullet ?? body) {
          blocks.add(ListItemBlock.text(p.trimLeft(), level: level.clamp(0, 8)));
        } else if (t.type == 5) {
          blocks.add(ParagraphBlock.text(p, align: ParaAlign.center));
        } else {
          blocks.add(ParagraphBlock.text(p));
        }
      }
    }
    return DocSection(SectionKind.slide, blocks,
        name: title.isEmpty ? 'Slide $number' : title, notes: notes == null || notes.isEmpty ? null : notes);
  }
}
