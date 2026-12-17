import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';
import '../core/pipeline.dart';
import '../services/converter_service.dart';
import '../services/output/file_output.dart';
import 'history.dart';
import 'settings.dart';

enum JobStatus { ready, converting, done, failed }

class FileJob {
  FileJob({
    required this.id,
    required this.name,
    required this.bytes,
    required this.source,
    required this.target,
    this.legacy = false,
  });

  final int id;
  final String name;
  final Uint8List bytes;
  final DocFormat source;

  /// .doc/.xls/.ppt opened through LibreOffice.
  final bool legacy;
  DocFormat target;
  JobStatus status = JobStatus.ready;
  ConversionOutput? output;
  String? error;

  /// Where the result was saved automatically, if it was.
  String? savedPath;
  Duration? elapsed;

  int get size => bytes.length;
  String get sourceExtension {
    final dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot + 1).toLowerCase() : source.extension;
  }
}

/// Default target for a source format: the most common conversion.
DocFormat defaultTarget(DocFormat source) => switch (source) {
      DocFormat.pdf => DocFormat.docx,
      DocFormat.ods || DocFormat.csv => DocFormat.xlsx,
      DocFormat.odp => DocFormat.pptx,
      DocFormat.odt => DocFormat.docx,
      DocFormat.md || DocFormat.txt || DocFormat.html || DocFormat.image => DocFormat.docx,
      _ => DocFormat.pdf,
    };

/// The queue of files on the Convert page.
class JobsController extends ChangeNotifier {
  JobsController(this.converter, this.history, this.settings);

  final ConverterService converter;
  final HistoryController history;
  final SettingsController settings;

  final jobs = <FileJob>[];
  var _nextId = 1;
  bool merge = false;
  DocFormat? bulkTarget;
  bool busy = false;

  /// Result of a merge (several files into one).
  ConversionOutput? mergedOutput;
  String? mergedError;

  /// Target preset by a quick action, used for the next files added.
  DocFormat? presetTarget;

  int get doneCount => jobs.where((j) => j.status == JobStatus.done).length;

  /// Adds files and returns the names that are not supported.
  List<String> addFiles(List<(String, Uint8List)> files) {
    final rejected = <String>[];
    for (final (name, bytes) in files) {
      DocFormat? source;
      var legacy = false;
      // A .doc/.xls/.ppt is only legacy binary when it has the OLE
      // signature; many are really RTF, HTML or text with that extension.
      if (isLegacyExtension(name) && isOleBytes(bytes)) {
        legacy = true;
        source = legacyFormats[name.substring(name.lastIndexOf('.') + 1).toLowerCase()];
      } else {
        source = sniffFormat(bytes, name);
      }
      if (source == null) {
        rejected.add(name);
        continue;
      }
      var target = presetTarget ?? bulkTarget ?? defaultTarget(source);
      if (target == source && !legacy) target = defaultTarget(source);
      if (target == source && !legacy) target = source == DocFormat.pdf ? DocFormat.docx : DocFormat.pdf;
      jobs.add(FileJob(id: _nextId++, name: name, bytes: bytes, source: source, target: target, legacy: legacy));
    }
    presetTarget = null;
    mergedOutput = null;
    mergedError = null;
    notifyListeners();
    return rejected;
  }

  void remove(FileJob job) {
    jobs.remove(job);
    mergedOutput = null;
    notifyListeners();
  }

  void clear() {
    jobs.clear();
    mergedOutput = null;
    mergedError = null;
    bulkTarget = null;
    notifyListeners();
  }

  void setTarget(FileJob job, DocFormat target) {
    job.target = target;
    if (job.status != JobStatus.converting) {
      job.status = JobStatus.ready;
      job.output = null;
      job.error = null;
    }
    notifyListeners();
  }

  void setBulkTarget(DocFormat target) {
    bulkTarget = target;
    for (final j in jobs) {
      if (j.source != target || j.legacy) setTarget(j, target);
    }
    mergedOutput = null;
    notifyListeners();
  }

  void setMerge(bool v) {
    merge = v;
    mergedOutput = null;
    mergedError = null;
    notifyListeners();
  }

  Future<void> convertOne(FileJob job) async {
    if (job.status == JobStatus.converting) return;
    job
      ..status = JobStatus.converting
      ..error = null
      ..savedPath = null
      ..output = null;
    notifyListeners();
    final sw = Stopwatch()..start();
    try {
      final out = await converter.convert(
          bytes: job.bytes, name: job.name, from: job.source, to: job.target, legacy: job.legacy);
      job
        ..output = out
        ..status = JobStatus.done
        ..elapsed = sw.elapsed
        ..savedPath = null;
      final dir = settings.outputDir;
      if (dir != null && FileOutput.isDesktop) {
        try {
          job.savedPath = await FileOutput.save(out.fileName, out.bytes, out.mime, directory: dir);
        } catch (_) {}
      }
      history.add(HistoryEntry(
        time: DateTime.now(),
        inputName: job.name,
        outputName: out.fileName,
        from: job.source,
        to: job.target,
        outputSize: out.bytes.length,
        engine: out.engine,
        success: true,
      ));
    } catch (e) {
      job
        ..status = JobStatus.failed
        ..error = _message(e);
      history.add(HistoryEntry(
        time: DateTime.now(),
        inputName: job.name,
        outputName: '',
        from: job.source,
        to: job.target,
        outputSize: 0,
        engine: '',
        success: false,
        error: job.error,
      ));
    }
    notifyListeners();
  }

  /// Converts every pending file (or merges them all into one).
  Future<void> convertAll() async {
    if (busy || jobs.isEmpty) return;
    busy = true;
    notifyListeners();
    try {
      if (merge && jobs.length > 1) {
        await _merge();
      } else {
        for (final j in List.of(jobs)) {
          // Skip finished files and files already being converted.
          if (j.status == JobStatus.ready || j.status == JobStatus.failed) await convertOne(j);
        }
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _merge() async {
    if (jobs.any((j) => j.status == JobStatus.converting)) return;
    final target = bulkTarget ?? jobs.first.target;
    mergedOutput = null;
    mergedError = null;
    for (final j in jobs) {
      j.status = JobStatus.converting;
    }
    notifyListeners();
    try {
      if (jobs.any((j) => j.legacy)) {
        throw Exception('Legacy .doc/.xls/.ppt files cannot be merged. Convert them first.');
      }
      final title = jobs.length == 1 ? jobs.first.name : 'merged';
      mergedOutput = await converter.merge(
        files: [for (final j in jobs) (j.bytes, j.name, j.source)],
        title: title.contains('.') ? title.substring(0, title.lastIndexOf('.')) : title,
        to: target,
      );
      for (final j in jobs) {
        j.status = JobStatus.done;
      }
      history.add(HistoryEntry(
        time: DateTime.now(),
        inputName: jobs.map((j) => j.name).join(', '),
        outputName: mergedOutput!.fileName,
        from: null,
        to: target,
        outputSize: mergedOutput!.bytes.length,
        engine: mergedOutput!.engine,
        success: true,
      ));
    } catch (e) {
      mergedError = _message(e);
      for (final j in jobs) {
        j.status = JobStatus.failed;
        j.error = mergedError;
      }
    }
  }

  List<(String, Uint8List)> get outputs => [
        if (mergedOutput != null) (mergedOutput!.fileName, mergedOutput!.bytes),
        if (mergedOutput == null)
          for (final j in jobs)
            if (j.output != null) (j.output!.fileName, j.output!.bytes),
      ];

  static String _message(Object e) {
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }
}
