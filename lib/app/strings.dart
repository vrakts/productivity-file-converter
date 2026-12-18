import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';

/// User interface texts in Greek and English.
class S {
  const S(this.el);

  /// Greek when true, English otherwise.
  final bool el;

  static S of(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    return S(locale?.languageCode == 'el');
  }

  String _t(String en, String gr) => el ? gr : en;

  String get appName => _t('File Converter', 'Μετατροπέας Αρχείων');
  String get tagline => _t('Convert documents, spreadsheets, presentations and PDFs — privately, on your device.',
      'Μετατρέψτε έγγραφα, λογιστικά φύλλα, παρουσιάσεις και PDF — ιδιωτικά, στη συσκευή σας.');

  // Navigation
  String get navConvert => _t('Convert', 'Μετατροπή');
  String get navHistory => _t('History', 'Ιστορικό');
  String get navFormats => _t('Formats', 'Μορφές');
  String get navSettings => _t('Settings', 'Ρυθμίσεις');

  // Drop zone
  String get dropTitle => _t('Drop files here', 'Σύρετε αρχεία εδώ');
  String get dropSubtitle => _t('or choose them from your device', 'ή επιλέξτε τα από τη συσκευή σας');
  String get dropRelease => _t('Release to add the files', 'Αφήστε για να προστεθούν τα αρχεία');
  String get browse => _t('Choose files', 'Επιλογή αρχείων');
  String get addMore => _t('Add files', 'Προσθήκη');
  String get quickActions => _t('Quick conversions', 'Γρήγορες μετατροπές');

  // Toolbar
  String get convertAllTo => _t('Convert all to', 'Μετατροπή όλων σε');
  String get convertAll => _t('Convert all', 'Μετατροπή όλων');
  String get mergeIntoOne => _t('Merge into one file', 'Συγχώνευση σε ένα αρχείο');
  String get mergeHint => _t('Combine every file into a single output', 'Ένωση όλων των αρχείων σε ένα αποτέλεσμα');
  String get clearAll => _t('Clear', 'Καθαρισμός');
  String get saveAll => _t('Save all', 'Αποθήκευση όλων');
  String filesCount(int n) => el ? '$n ${n == 1 ? 'αρχείο' : 'αρχεία'}' : '$n ${n == 1 ? 'file' : 'files'}';
  String doneCount(int done, int total) => _t('$done of $total converted', '$done από $total μετατράπηκαν');

  // Job tile
  String get to => _t('to', 'σε');
  String get convert => _t('Convert', 'Μετατροπή');
  String get converting => _t('Converting…', 'Μετατροπή…');
  String get ready => _t('Ready', 'Έτοιμο');
  String get done => _t('Done', 'Ολοκληρώθηκε');
  String get failed => _t('Failed', 'Απέτυχε');
  String get save => _t('Save', 'Αποθήκευση');
  String get share => _t('Share', 'Κοινοποίηση');
  String get preview => _t('Preview', 'Προεπισκόπηση');
  String get remove => _t('Remove', 'Αφαίρεση');
  String get retry => _t('Retry', 'Ξανά');
  String get legacyReady => _t('Office 97-2003 file · Ready', 'Αρχείο Office 97-2003 · Έτοιμο');
  String viaEngine(String engine) => _t('via $engine', 'μέσω $engine');
  String get mergedResult => _t('Merged document', 'Συγχωνευμένο έγγραφο');

  // Caveats
  String caveat(String key) => switch (key) {
        'pdfSource' => _t('PDF text is extracted; images and exact layout are not kept.',
            'Από το PDF εξάγεται το κείμενο· εικόνες και ακριβής διάταξη δεν διατηρούνται.'),
        'shapeChange' => _t('Content is adapted to the new format (pages ↔ sheets ↔ slides).',
            'Το περιεχόμενο προσαρμόζεται στη νέα μορφή (σελίδες ↔ φύλλα ↔ διαφάνειες).'),
        'csvValuesOnly' => _t('CSV keeps values only (no formatting). Several sheets are saved as a ZIP.',
            'Το CSV κρατά μόνο τιμές (χωρίς μορφοποίηση). Πολλά φύλλα αποθηκεύονται ως ZIP.'),
        'ocr' => _t('Text recognised with OCR (Greek and English): check names and numbers.',
            'Το κείμενο αναγνωρίστηκε με OCR (ελληνικά και αγγλικά): ελέγξτε ονόματα και αριθμούς.'),
        'ocrSkipped' => _t('Some pages are scanned images and were skipped: install Tesseract to read them.',
            'Ορισμένες σελίδες είναι σκαναρισμένες εικόνες και παραλείφθηκαν: εγκαταστήστε το Tesseract για να διαβαστούν.'),
        'imageOutput' => _t('One PNG per page; several pages are saved as a ZIP.',
            'Ένα PNG ανά σελίδα· πολλές σελίδες αποθηκεύονται ως ZIP.'),
        'legacyBuiltin' => _t(
            'Office 97-2003 file read by the built-in engine: text, tables, sheets and slides are kept, but not images or exact layout. Install LibreOffice (desktop) for full fidelity.',
            'Αρχείο Office 97-2003 με την ενσωματωμένη μηχανή: διατηρούνται κείμενο, πίνακες, φύλλα και διαφάνειες, όχι εικόνες ή ακριβής διάταξη. Για πλήρη πιστότητα εγκαταστήστε το LibreOffice (desktop).'),
        'slidesDrawn' => _t(
            'Slides drawn by the built-in engine: pictures, shapes, colours, backgrounds and tables keep their place. Charts, shadows and 3-D effects are not drawn; install LibreOffice (desktop) for those.',
            'Οι διαφάνειες σχεδιάστηκαν από την ενσωματωμένη μηχανή: εικόνες, σχήματα, χρώματα, φόντα και πίνακες μένουν στη θέση τους. Γραφήματα, σκιές και τρισδιάστατα εφέ δεν σχεδιάζονται· για αυτά εγκαταστήστε το LibreOffice (desktop).'),
        'builtinFidelity' => _t('Built-in engine: text, headings, lists, tables and basic styles are kept; images are not.',
            'Ενσωματωμένη μηχανή: διατηρούνται κείμενο, επικεφαλίδες, λίστες, πίνακες και βασική μορφοποίηση· όχι εικόνες.'),
        _ => key,
      };

  // Messages
  String savedTo(String path) => _t('Saved to $path', 'Αποθηκεύτηκε: $path');
  String get saved => _t('Saved', 'Αποθηκεύτηκε');
  String get saveCancelled => _t('Save cancelled', 'Η αποθήκευση ακυρώθηκε');
  String unsupportedFiles(String names) => _t('Not supported: $names', 'Δεν υποστηρίζονται: $names');
  String get nothingToSave => _t('Nothing converted yet', 'Δεν υπάρχει μετατροπή ακόμη');
  String errorPrefix(String e) => _t('Error: $e', 'Σφάλμα: $e');
  String get emptyListHint => _t('Your files will appear here.', 'Τα αρχεία σας θα εμφανιστούν εδώ.');

  // Preview
  String get previewTitle => _t('Content preview', 'Προεπισκόπηση περιεχομένου');
  String previewStats(int sections, int paragraphs, int tables) => _t(
      '$sections sections · $paragraphs paragraphs · $tables tables',
      '$sections ενότητες · $paragraphs παράγραφοι · $tables πίνακες');
  String get close => _t('Close', 'Κλείσιμο');
  String moreRows(int n) => _t('… $n more rows', '… ακόμη $n γραμμές');
  String get emptyDocument => _t('No content found.', 'Δεν βρέθηκε περιεχόμενο.');
  String get sheet => _t('Sheet', 'Φύλλο');
  String get slide => _t('Slide', 'Διαφάνεια');

  // History
  String get historyEmpty => _t('No conversions yet.', 'Δεν υπάρχουν μετατροπές ακόμη.');
  String get clearHistory => _t('Clear history', 'Διαγραφή ιστορικού');
  String get historyNote => _t('Only file names and formats are kept, never file contents.',
      'Κρατούνται μόνο ονόματα και μορφές αρχείων, ποτέ το περιεχόμενό τους.');

  // Formats page
  String get formatsTitle => _t('Supported formats', 'Υποστηριζόμενες μορφές');
  String get formatsIntro => _t(
      'Every format can be converted into every other one. Content is adapted when the shape changes: a document becomes slides split at headings, tables become sheets, sheets become tables.',
      'Κάθε μορφή μετατρέπεται σε οποιαδήποτε άλλη. Όταν αλλάζει το είδος, το περιεχόμενο προσαρμόζεται: ένα έγγραφο γίνεται διαφάνειες ανά επικεφαλίδα, οι πίνακες γίνονται φύλλα και τα φύλλα πίνακες.');
  String get openFormat => _t('Open format', 'Ανοιχτή μορφή');
  String get ocrNote => _t(
      'Images and scanned PDFs are read with Tesseract OCR, in Greek and English. Documents can also be saved as images (one PNG per page).',
      'Οι εικόνες και τα σκαναρισμένα PDF διαβάζονται με Tesseract OCR, σε ελληνικά και αγγλικά. Τα έγγραφα μπορούν επίσης να αποθηκευτούν ως εικόνες (ένα PNG ανά σελίδα).');
  String get ocrTitle => _t('Text recognition (OCR)', 'Αναγνώριση κειμένου (OCR)');
  String get ocrReady => _t('Ready: Greek and English models are built in.', 'Έτοιμο: τα μοντέλα ελληνικών και αγγλικών είναι ενσωματωμένα.');
  String tesseractFound(String path) => _t('Tesseract found: $path', 'Βρέθηκε Tesseract: $path');
  String tesseractNotFound(String install) => _t(
      'Tesseract not found. To read images and scans, install it: $install',
      'Δεν βρέθηκε Tesseract. Για να διαβάζονται εικόνες και σκαναρισμένα έγγραφα, εγκαταστήστε το: $install');
  String get recognizing => _t('Recognising text…', 'Αναγνώριση κειμένου…');
  String get legacyNote => _t(
      'Legacy .doc, .xls and .ppt files open on every platform: text, tables, sheets and slides are read by the built-in engine. With LibreOffice installed (desktop) they also keep images and layout.',
      'Τα παλιά .doc, .xls και .ppt ανοίγουν σε όλες τις πλατφόρμες: κείμενο, πίνακες, φύλλα και διαφάνειες διαβάζονται από την ενσωματωμένη μηχανή. Με εγκατεστημένο LibreOffice (desktop) διατηρούν και εικόνες και διάταξη.');
  String category(FormatCategory c) => switch (c) {
        FormatCategory.document => _t('Documents', 'Έγγραφα'),
        FormatCategory.spreadsheet => _t('Spreadsheets', 'Λογιστικά φύλλα'),
        FormatCategory.presentation => _t('Presentations', 'Παρουσιάσεις'),
        FormatCategory.pdf => 'PDF',
        FormatCategory.text => _t('Web & text', 'Web & κείμενο'),
        FormatCategory.image => _t('Images (text recognition)', 'Εικόνες (αναγνώριση κειμένου)'),
      };
  String get enginesTitle => _t('Conversion engines', 'Μηχανές μετατροπής');
  String get engineBuiltinDesc => _t(
      'Pure Dart, works everywhere (Windows, macOS, Linux, Android, iOS, web) and offline. Keeps text, headings, lists, tables and basic formatting.',
      'Καθαρή Dart, δουλεύει παντού (Windows, macOS, Linux, Android, iOS, web) και χωρίς σύνδεση. Διατηρεί κείμενο, επικεφαλίδες, λίστες, πίνακες και βασική μορφοποίηση.');
  String get engineLoDesc => _t(
      'Uses a local LibreOffice installation on desktop for high-fidelity conversions that keep layout, images and styles.',
      'Χρησιμοποιεί τοπική εγκατάσταση LibreOffice σε desktop για μετατροπές υψηλής πιστότητας που διατηρούν διάταξη, εικόνες και στυλ.');

  // Settings
  String get appearance => _t('Appearance', 'Εμφάνιση');
  String get theme => _t('Theme', 'Θέμα');
  String get themeSystem => _t('System', 'Συστήματος');
  String get themeLight => _t('Light', 'Φωτεινό');
  String get themeDark => _t('Dark', 'Σκοτεινό');
  String get language => _t('Language', 'Γλώσσα');
  String get conversion => _t('Conversion', 'Μετατροπή');
  String get engine => _t('Engine', 'Μηχανή');
  String get engineAuto => _t('Automatic', 'Αυτόματη');
  String get engineAutoDesc => _t('LibreOffice when it gives a better result, otherwise built-in',
      'LibreOffice όταν δίνει καλύτερο αποτέλεσμα, αλλιώς ενσωματωμένη');
  String get engineBuiltin => _t('Built-in', 'Ενσωματωμένη');
  String get engineLo => 'LibreOffice';
  String loFound(String path) => _t('LibreOffice found: $path', 'Βρέθηκε LibreOffice: $path');
  String get loNotFound => _t('LibreOffice not found. Install it from libreoffice.org for high-fidelity conversions.',
      'Δεν βρέθηκε LibreOffice. Εγκαταστήστε το από το libreoffice.org για μετατροπές υψηλής πιστότητας.');
  String get loDesktopOnly => _t('LibreOffice is available on desktop only.', 'Το LibreOffice είναι διαθέσιμο μόνο σε desktop.');
  String get loPath => _t('LibreOffice executable (optional)', 'Εκτελέσιμο LibreOffice (προαιρετικό)');
  String get detect => _t('Detect', 'Εντοπισμός');
  String get pdfPageSize => _t('PDF page size', 'Μέγεθος σελίδας PDF');
  String get csvDelimiter => _t('CSV delimiter', 'Διαχωριστικό CSV');
  String get comma => _t('Comma ( , )', 'Κόμμα ( , )');
  String get semicolon => _t('Semicolon ( ; )', 'Ερωτηματικό ( ; )');
  String get tab => _t('Tab', 'Tab');
  String get csvBom => _t('Add UTF-8 BOM to CSV (Excel friendly)', 'Προσθήκη UTF-8 BOM στο CSV (για Excel)');
  String get output => _t('Output', 'Αποθήκευση');
  String get outputFolder => _t('Save automatically to folder', 'Αυτόματη αποθήκευση σε φάκελο');
  String get askEveryTime => _t('Ask every time', 'Ερώτηση κάθε φορά');
  String get chooseFolder => _t('Choose folder', 'Επιλογή φακέλου');
  String get about => _t('About', 'Σχετικά');
  String get aboutText => _t(
      'Files are converted locally and never uploaded. Fonts: Liberation Sans (SIL Open Font License).',
      'Τα αρχεία μετατρέπονται τοπικά και δεν ανεβαίνουν πουθενά. Γραμματοσειρές: Liberation Sans (SIL Open Font License).');
  String get privacyBadge => _t('100% on-device', '100% στη συσκευή');
}
