import 'dart:convert';
import 'dart:typed_data';

import 'package:file_converter/app/history.dart';
import 'package:file_converter/app/jobs.dart';
import 'package:file_converter/app/settings.dart';
import 'package:file_converter/core/formats.dart';
import 'package:file_converter/main.dart';
import 'package:file_converter/services/converter_service.dart';
import 'package:file_converter/services/ocr/ocr_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<FileConverterApp> buildApp({String language = 'en'}) async {
  SharedPreferences.setMockInitialValues({'language': language});
  final settings = SettingsController();
  await settings.load();
  final history = HistoryController();
  await history.load();
  final converter = ConverterService(settings, OcrService());
  final jobs = JobsController(converter, history, settings);
  return FileConverterApp(settings: settings, history: history, converter: converter, jobs: jobs);
}

void main() {
  testWidgets('convert page shows the drop zone and quick actions', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(await buildApp());
    await tester.pumpAndSettle();
    expect(find.text('File Converter'), findsWidgets);
    expect(find.text('Drop files here'), findsOneWidget);
    expect(find.text('Word → PDF'), findsOneWidget);
  });

  testWidgets('added files appear with a target format', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await buildApp();
    await tester.pumpWidget(app);
    final rejected = app.jobs.addFiles([
      ('notes.md', Uint8List.fromList(utf8.encode('# Hi\n\ntext'))),
      ('setup.exe', Uint8List.fromList([0x4D, 0x5A, 0x90, 0x00])),
    ]);
    await tester.pumpAndSettle();
    expect(rejected, ['setup.exe']);
    expect(find.text('notes.md'), findsOneWidget);
    expect(app.jobs.jobs.single.target, DocFormat.docx);
    expect(find.text('Convert all'), findsOneWidget);
  });

  testWidgets('greek interface and phone layout', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(await buildApp(language: 'el'));
    await tester.pumpAndSettle();
    expect(find.text('Σύρετε αρχεία εδώ'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('Ρυθμίσεις'));
    await tester.pumpAndSettle();
    expect(find.text('Γλώσσα'), findsOneWidget);
  });
}
