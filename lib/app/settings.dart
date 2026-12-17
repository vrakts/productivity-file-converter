import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/pipeline.dart';

enum EngineMode { auto, builtin, libreoffice }

/// User preferences, persisted with shared_preferences.
class SettingsController extends ChangeNotifier {
  SharedPreferences? _prefs;

  ThemeMode themeMode = ThemeMode.system;

  /// null = follow the system language.
  String? languageCode;
  EngineMode engine = EngineMode.auto;
  String libreOfficePath = '';
  PdfPageSize pdfPageSize = PdfPageSize.a4;
  String csvDelimiter = ',';
  bool csvBom = true;

  /// Desktop only: when set, results are written here automatically.
  String? outputDir;

  Future<void> load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (_) {
      return; // Preferences unavailable (e.g. tests): keep defaults.
    }
    final p = _prefs!;
    themeMode = ThemeMode.values.elementAtOrNull(p.getInt('themeMode') ?? 0) ?? ThemeMode.system;
    languageCode = p.getString('language');
    engine = EngineMode.values.elementAtOrNull(p.getInt('engine') ?? 0) ?? EngineMode.auto;
    libreOfficePath = p.getString('loPath') ?? '';
    pdfPageSize = PdfPageSize.values.elementAtOrNull(p.getInt('pdfPageSize') ?? 0) ?? PdfPageSize.a4;
    csvDelimiter = p.getString('csvDelimiter') ?? ',';
    csvBom = p.getBool('csvBom') ?? true;
    outputDir = p.getString('outputDir');
    notifyListeners();
  }

  ConvertOptions options(PdfFontData? fonts) => ConvertOptions(
        pdfPageSize: pdfPageSize,
        csvDelimiter: csvDelimiter,
        csvBom: csvBom,
        pdfFonts: fonts,
      );

  void setThemeMode(ThemeMode m) {
    themeMode = m;
    _prefs?.setInt('themeMode', m.index);
    notifyListeners();
  }

  void setLanguage(String? code) {
    languageCode = code;
    if (code == null) {
      _prefs?.remove('language');
    } else {
      _prefs?.setString('language', code);
    }
    notifyListeners();
  }

  void setEngine(EngineMode e) {
    engine = e;
    _prefs?.setInt('engine', e.index);
    notifyListeners();
  }

  void setLibreOfficePath(String path) {
    libreOfficePath = path;
    _prefs?.setString('loPath', path);
    notifyListeners();
  }

  void setPdfPageSize(PdfPageSize s) {
    pdfPageSize = s;
    _prefs?.setInt('pdfPageSize', s.index);
    notifyListeners();
  }

  void setCsvDelimiter(String d) {
    csvDelimiter = d;
    _prefs?.setString('csvDelimiter', d);
    notifyListeners();
  }

  void setCsvBom(bool v) {
    csvBom = v;
    _prefs?.setBool('csvBom', v);
    notifyListeners();
  }

  void setOutputDir(String? dir) {
    outputDir = dir;
    if (dir == null) {
      _prefs?.remove('outputDir');
    } else {
      _prefs?.setString('outputDir', dir);
    }
    notifyListeners();
  }
}
