/// Supported file formats and their metadata.
library;

enum FormatCategory { document, spreadsheet, presentation, pdf, text, image }

enum DocFormat {
  docx('docx', 'Word', 'Microsoft Word', FormatCategory.document,
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
  odt('odt', 'ODT', 'OpenDocument Text', FormatCategory.document,
      'application/vnd.oasis.opendocument.text'),
  rtf('rtf', 'RTF', 'Rich Text Format', FormatCategory.document,
      'application/rtf'),
  xlsx('xlsx', 'Excel', 'Microsoft Excel', FormatCategory.spreadsheet,
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
  ods('ods', 'ODS', 'OpenDocument Spreadsheet', FormatCategory.spreadsheet,
      'application/vnd.oasis.opendocument.spreadsheet'),
  csv('csv', 'CSV', 'Comma Separated Values', FormatCategory.spreadsheet,
      'text/csv'),
  pptx('pptx', 'PowerPoint', 'Microsoft PowerPoint',
      FormatCategory.presentation,
      'application/vnd.openxmlformats-officedocument.presentationml.presentation'),
  odp('odp', 'ODP', 'OpenDocument Presentation', FormatCategory.presentation,
      'application/vnd.oasis.opendocument.presentation'),
  pdf('pdf', 'PDF', 'Portable Document Format', FormatCategory.pdf,
      'application/pdf'),
  html('html', 'HTML', 'Web Page', FormatCategory.text, 'text/html'),
  md('md', 'Markdown', 'Markdown', FormatCategory.text, 'text/markdown'),
  txt('txt', 'Text', 'Plain Text', FormatCategory.text, 'text/plain'),

  /// Images are read with OCR (text recognition) and written as one PNG
  /// per page.
  image('png', 'Image', 'Image (PNG, JPG, TIFF…)', FormatCategory.image, 'image/png');

  const DocFormat(
      this.extension, this.label, this.description, this.category, this.mime);

  final String extension;
  final String label;
  final String description;
  final FormatCategory category;
  final String mime;

  /// Every extension (lower case, without dot) accepted for this format.
  List<String> get aliases => switch (this) {
        DocFormat.html => const ['html', 'htm', 'xhtml'],
        DocFormat.md => const ['md', 'markdown'],
        DocFormat.txt => const ['txt', 'text', 'log'],
        DocFormat.csv => const ['csv', 'tsv'],
        DocFormat.image => const ['png', 'jpg', 'jpeg', 'tif', 'tiff', 'bmp', 'webp', 'gif'],
        _ => [extension],
      };

  bool get isOpenFormat => const {
        DocFormat.odt,
        DocFormat.ods,
        DocFormat.odp,
        DocFormat.rtf,
        DocFormat.csv,
        DocFormat.html,
        DocFormat.md,
        DocFormat.txt,
      }.contains(this);

  static DocFormat? fromFileName(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return null;
    final ext = name.substring(dot + 1).toLowerCase();
    for (final f in DocFormat.values) {
      if (f.aliases.contains(ext)) return f;
    }
    return null;
  }

  static List<String> get allExtensions =>
      [for (final f in DocFormat.values) ...f.aliases];

  /// Formats this format can be converted into. Everything can be converted
  /// into everything else; the content is adapted to the target's shape
  /// (pages, sheets or slides).
  List<DocFormat> get targets =>
      DocFormat.values.where((f) => f != this).toList();
}

String baseName(String fileName) {
  final slash = fileName.lastIndexOf(RegExp(r'[/\\]'));
  final name = slash >= 0 ? fileName.substring(slash + 1) : fileName;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var v = bytes / 1024;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${units[i]}';
}
