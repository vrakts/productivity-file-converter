import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';

/// Brand-like colour and icon per format.
extension FormatStyle on DocFormat {
  Color get color => switch (this) {
        DocFormat.docx => const Color(0xFF2B579A),
        DocFormat.odt => const Color(0xFF1E88E5),
        DocFormat.rtf => const Color(0xFF5C6BC0),
        DocFormat.xlsx => const Color(0xFF217346),
        DocFormat.ods => const Color(0xFF43A047),
        DocFormat.csv => const Color(0xFF00897B),
        DocFormat.pptx => const Color(0xFFD24726),
        DocFormat.odp => const Color(0xFFF57C00),
        DocFormat.pdf => const Color(0xFFD32F2F),
        DocFormat.html => const Color(0xFFE44D26),
        DocFormat.md => const Color(0xFF455A64),
        DocFormat.txt => const Color(0xFF78909C),
        DocFormat.image => const Color(0xFF8E24AA),
      };

  IconData get icon => switch (category) {
        FormatCategory.document => Icons.description_outlined,
        FormatCategory.spreadsheet => Icons.table_chart_outlined,
        FormatCategory.presentation => Icons.slideshow_outlined,
        FormatCategory.pdf => Icons.picture_as_pdf_outlined,
        FormatCategory.text => this == DocFormat.html ? Icons.code : Icons.notes,
        FormatCategory.image => Icons.image_outlined,
      };
}

IconData categoryIcon(FormatCategory c) => switch (c) {
      FormatCategory.document => Icons.description_outlined,
      FormatCategory.spreadsheet => Icons.table_chart_outlined,
      FormatCategory.presentation => Icons.slideshow_outlined,
      FormatCategory.pdf => Icons.picture_as_pdf_outlined,
      FormatCategory.text => Icons.code,
      FormatCategory.image => Icons.image_outlined,
    };

/// A small coloured tile showing a file extension.
class FormatBadge extends StatelessWidget {
  const FormatBadge({super.key, required this.format, this.label, this.size = 44});

  final DocFormat format;

  /// Text to show instead of the format's extension (e.g. "doc").
  final String? label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final text = (label ?? format.extension).toUpperCase();
    return Container(
      width: size,
      height: size * 1.18,
      decoration: BoxDecoration(
        color: format.color,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(size * 0.14),
          bottomLeft: Radius.circular(size * 0.14),
          bottomRight: Radius.circular(size * 0.14),
          topRight: Radius.circular(size * 0.34),
        ),
        boxShadow: [
          BoxShadow(color: format.color.withValues(alpha: 0.28), blurRadius: 8, offset: const Offset(0, 3)),
        ],
      ),
      alignment: Alignment.bottomCenter,
      padding: EdgeInsets.only(bottom: size * 0.14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(format.icon, size: size * 0.38, color: Colors.white.withValues(alpha: 0.92)),
          SizedBox(height: size * 0.04),
          Text(
            text,
            maxLines: 1,
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: size * (text.length > 3 ? 0.21 : 0.25),
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Dropdown items for choosing a target format, grouped by category.
List<DropdownMenuEntry<DocFormat>> formatMenuEntries(Iterable<DocFormat> formats) => [
      for (final f in formats)
        DropdownMenuEntry<DocFormat>(
          value: f,
          label: '${f.label} (.${f.extension})',
          leadingIcon: Icon(f.icon, color: f.color, size: 20),
        ),
    ];
