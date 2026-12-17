import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/formats.dart';

class HistoryEntry {
  HistoryEntry({
    required this.time,
    required this.inputName,
    required this.outputName,
    required this.from,
    required this.to,
    required this.outputSize,
    required this.engine,
    required this.success,
    this.error,
  });

  final DateTime time;
  final String inputName;
  final String outputName;
  final DocFormat? from;
  final DocFormat to;
  final int outputSize;
  final String engine;
  final bool success;
  final String? error;

  Map<String, Object?> toJson() => {
        't': time.millisecondsSinceEpoch,
        'in': inputName,
        'out': outputName,
        'from': from?.name,
        'to': to.name,
        'size': outputSize,
        'engine': engine,
        'ok': success,
        'err': error,
      };

  static HistoryEntry? fromJson(Map<String, Object?> j) {
    final to = DocFormat.values.where((f) => f.name == j['to']).firstOrNull;
    if (to == null) return null;
    return HistoryEntry(
      time: DateTime.fromMillisecondsSinceEpoch((j['t'] as num?)?.toInt() ?? 0),
      inputName: j['in'] as String? ?? '',
      outputName: j['out'] as String? ?? '',
      from: DocFormat.values.where((f) => f.name == j['from']).firstOrNull,
      to: to,
      outputSize: (j['size'] as num?)?.toInt() ?? 0,
      engine: j['engine'] as String? ?? '',
      success: j['ok'] as bool? ?? true,
      error: j['err'] as String?,
    );
  }
}

/// Keeps a log of recent conversions (metadata only, never content).
class HistoryController extends ChangeNotifier {
  static const _key = 'history';
  static const _max = 200;

  SharedPreferences? _prefs;
  final entries = <HistoryEntry>[];

  Future<void> load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final raw = _prefs!.getString(_key);
      if (raw != null) {
        final list = jsonDecode(raw) as List;
        entries
          ..clear()
          ..addAll(list.whereType<Map<String, Object?>>().map(HistoryEntry.fromJson).nonNulls);
      }
    } catch (_) {}
    notifyListeners();
  }

  void add(HistoryEntry e) {
    entries.insert(0, e);
    if (entries.length > _max) entries.removeRange(_max, entries.length);
    _save();
    notifyListeners();
  }

  void clear() {
    entries.clear();
    _save();
    notifyListeners();
  }

  void _save() {
    _prefs?.setString(_key, jsonEncode(entries.map((e) => e.toJson()).toList()));
  }
}
