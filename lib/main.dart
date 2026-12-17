import 'package:material_ui/material_ui.dart';

import 'app/history.dart';
import 'app/jobs.dart';
import 'app/scope.dart';
import 'app/settings.dart';
import 'services/converter_service.dart';
import 'services/ocr/ocr_service.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = SettingsController();
  await settings.load();
  final history = HistoryController()..load();
  final converter = ConverterService(settings, OcrService())..init();
  final jobs = JobsController(converter, history, settings);
  runApp(FileConverterApp(settings: settings, history: history, converter: converter, jobs: jobs));
}

class FileConverterApp extends StatelessWidget {
  const FileConverterApp({
    super.key,
    required this.settings,
    required this.history,
    required this.converter,
    required this.jobs,
  });

  final SettingsController settings;
  final HistoryController history;
  final ConverterService converter;
  final JobsController jobs;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      settings: settings,
      history: history,
      converter: converter,
      jobs: jobs,
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          onGenerateTitle: (context) => Localizations.localeOf(context).languageCode == 'el'
              ? 'Μετατροπέας Αρχείων'
              : 'File Converter',
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: settings.themeMode,
          locale: settings.languageCode == null ? null : Locale(settings.languageCode!),
          supportedLocales: const [Locale('en'), Locale('el')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const AppShell(),
        ),
      ),
    );
  }
}
