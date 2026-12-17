import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../app/settings.dart';
import '../../app/strings.dart';
import '../../core/pipeline.dart';
import '../../services/ocr/ocr_service.dart';
import '../../services/output/file_output.dart';
import '../shell.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _loPath;

  @override
  void initState() {
    super.initState();
    _loPath = TextEditingController(text: AppScope.of(context).settings.libreOfficePath);
  }

  @override
  void dispose() {
    _loPath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scope = AppScope.of(context);
    final settings = scope.settings;
    final converter = scope.converter;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: Listenable.merge([settings, converter, converter.ocr]),
      builder: (context, _) => PageFrame(
        title: s.navSettings,
        children: [
          _Section(title: s.appearance, children: [
            _Row(
              icon: Icons.palette_outlined,
              title: s.theme,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: ThemeMode.system, label: Text(s.themeSystem), icon: const Icon(Icons.brightness_auto_outlined)),
                  ButtonSegment(value: ThemeMode.light, label: Text(s.themeLight), icon: const Icon(Icons.light_mode_outlined)),
                  ButtonSegment(value: ThemeMode.dark, label: Text(s.themeDark), icon: const Icon(Icons.dark_mode_outlined)),
                ],
                selected: {settings.themeMode},
                onSelectionChanged: (v) => settings.setThemeMode(v.first),
              ),
            ),
            _Row(
              icon: Icons.translate,
              title: s.language,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: '', label: Text(s.themeSystem)),
                  const ButtonSegment(value: 'el', label: Text('Ελληνικά')),
                  const ButtonSegment(value: 'en', label: Text('English')),
                ],
                selected: {settings.languageCode ?? ''},
                onSelectionChanged: (v) => settings.setLanguage(v.first.isEmpty ? null : v.first),
              ),
            ),
          ]),
          _Section(title: s.conversion, children: [
            _Row(
              icon: Icons.settings_suggest_outlined,
              title: s.engine,
              subtitle: settings.engine == EngineMode.auto ? s.engineAutoDesc : null,
              child: SegmentedButton<EngineMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: EngineMode.auto, label: Text(s.engineAuto)),
                  ButtonSegment(value: EngineMode.builtin, label: Text(s.engineBuiltin)),
                  ButtonSegment(
                      value: EngineMode.libreoffice, label: Text(s.engineLo), enabled: converter.libreOfficeSupported),
                ],
                selected: {settings.engine},
                onSelectionChanged: (v) => settings.setEngine(v.first),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: _LibreOfficeStatus(controller: _loPath),
            ),
            ListTile(
              leading: const Icon(Icons.document_scanner_outlined),
              title: Text(s.ocrTitle),
              subtitle: Text(!converter.ocr.needsExternalTesseract
                  ? s.ocrReady
                  : converter.ocr.cliExecutable != null
                      ? s.tesseractFound(converter.ocr.cliExecutable!)
                      : s.tesseractNotFound(tesseractInstallHint)),
              trailing: converter.ocr.needsExternalTesseract
                  ? FilledButton.tonal(
                      onPressed: converter.ocr.detecting ? null : converter.ocr.detect, child: Text(s.detect))
                  : Icon(Icons.check_circle_outline, color: scheme.primary),
            ),
            _Row(
              icon: Icons.description_outlined,
              title: s.pdfPageSize,
              child: SegmentedButton<PdfPageSize>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: PdfPageSize.a4, label: Text('A4')),
                  ButtonSegment(value: PdfPageSize.letter, label: Text('Letter')),
                ],
                selected: {settings.pdfPageSize},
                onSelectionChanged: (v) => settings.setPdfPageSize(v.first),
              ),
            ),
            _Row(
              icon: Icons.table_rows_outlined,
              title: s.csvDelimiter,
              child: DropdownButton<String>(
                value: settings.csvDelimiter,
                underline: const SizedBox(),
                borderRadius: BorderRadius.circular(12),
                items: [
                  DropdownMenuItem(value: ',', child: Text(s.comma)),
                  DropdownMenuItem(value: ';', child: Text(s.semicolon)),
                  DropdownMenuItem(value: '\t', child: Text(s.tab)),
                ],
                onChanged: (v) => settings.setCsvDelimiter(v ?? ','),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.text_fields),
              title: Text(s.csvBom),
              value: settings.csvBom,
              onChanged: settings.setCsvBom,
            ),
          ]),
          if (FileOutput.isDesktop)
            _Section(title: s.output, children: [
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(s.outputFolder),
                subtitle: Text(settings.outputDir ?? s.askEveryTime),
                trailing: Wrap(spacing: 8, children: [
                  if (settings.outputDir != null)
                    IconButton(onPressed: () => settings.setOutputDir(null), icon: const Icon(Icons.close)),
                  OutlinedButton(
                    onPressed: () async {
                      final dir = await FileOutput.pickDirectory();
                      if (dir != null) settings.setOutputDir(dir);
                    },
                    child: Text(s.chooseFolder),
                  ),
                ]),
              ),
            ]),
          _Section(title: s.about, children: [
            ListTile(
              leading: const AppLogo(size: 36),
              title: Text(s.appName),
              subtitle: Text(s.aboutText),
            ),
            ListTile(
              leading: Icon(Icons.lock_outline, color: scheme.primary),
              title: Text(s.privacyBadge),
            ),
          ]),
        ],
      ),
    );
  }
}

class _LibreOfficeStatus extends StatelessWidget {
  const _LibreOfficeStatus({required this.controller});
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scope = AppScope.of(context);
    final converter = scope.converter;
    final scheme = Theme.of(context).colorScheme;
    if (!converter.libreOfficeSupported) {
      return Text(s.loDesktopOnly, style: TextStyle(color: scheme.outline));
    }
    final found = converter.libreOfficeExecutable;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: (found != null ? const Color(0xFF2E7D32) : scheme.error).withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(found != null ? Icons.check_circle_outline : Icons.warning_amber_rounded,
              color: found != null ? const Color(0xFF2E7D32) : scheme.error),
          const SizedBox(width: 10),
          Expanded(child: Text(found != null ? s.loFound(found) : s.loNotFound)),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: s.loPath,
              hintText: '/usr/bin/soffice',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onSubmitted: (v) {
              scope.settings.setLibreOfficePath(v);
              converter.detectLibreOffice();
            },
          ),
        ),
        const SizedBox(width: 10),
        FilledButton.tonal(
          onPressed: converter.detecting
              ? null
              : () {
                  scope.settings.setLibreOfficePath(controller.text);
                  converter.detectLibreOffice();
                },
          child: Text(s.detect),
        ),
      ]),
    ]);
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(title.toUpperCase(),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  letterSpacing: 1.1, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(children: children)),
        ),
      ]),
    );
  }
}

/// A settings row whose control moves below the title on narrow screens.
class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, this.subtitle, required this.child});
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = Row(children: [
      Icon(icon, color: scheme.onSurfaceVariant),
      const SizedBox(width: 16),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.bodyLarge),
          if (subtitle != null)
            Text(subtitle!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ]),
      ),
    ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 640) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            label,
            const SizedBox(height: 10),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: child),
          ]);
        }
        return Row(children: [Expanded(child: label), const SizedBox(width: 16), child]);
      }),
    );
  }
}
