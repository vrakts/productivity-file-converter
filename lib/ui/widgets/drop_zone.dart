import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';

typedef FilesCallback = void Function(List<(String, Uint8List)> files);

/// Area that accepts dropped files and has a "choose files" button.
class DropZone extends StatefulWidget {
  const DropZone({super.key, required this.onFiles, required this.onBrowse, this.compact = false});

  final FilesCallback onFiles;
  final VoidCallback onBrowse;
  final bool compact;

  @override
  State<DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<DropZone> {
  var _hover = false;

  Future<void> _onDrop(DropDoneDetails d) async {
    setState(() => _hover = false);
    final files = <(String, Uint8List)>[];
    Future<void> add(DropItem item) async {
      if (item is DropItemDirectory) {
        for (final c in item.children) {
          await add(c);
        }
        return;
      }
      try {
        files.add((item.name, await item.readAsBytes()));
      } catch (_) {}
    }

    for (final f in d.files) {
      await add(f);
    }
    if (files.isNotEmpty) widget.onFiles(files);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final color = _hover ? scheme.primary : scheme.outline.withValues(alpha: 0.6);

    final content = widget.compact
        ? Row(children: [
            Icon(Icons.upload_file_rounded, color: scheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(_hover ? s.dropRelease : '${s.dropTitle} ${s.dropSubtitle}',
                  style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(onPressed: widget.onBrowse, icon: const Icon(Icons.add), label: Text(s.addMore)),
          ])
        : Column(mainAxisSize: MainAxisSize.min, children: [
            AnimatedScale(
              scale: _hover ? 1.12 : 1,
              duration: const Duration(milliseconds: 200),
              child: Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.cloud_upload_outlined, size: 38, color: scheme.onPrimaryContainer),
              ),
            ),
            const SizedBox(height: 16),
            Text(_hover ? s.dropRelease : s.dropTitle,
                textAlign: TextAlign.center, style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(s.dropSubtitle, textAlign: TextAlign.center, style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 18),
            FilledButton.icon(onPressed: widget.onBrowse, icon: const Icon(Icons.folder_open), label: Text(s.browse)),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in const ['DOCX', 'XLSX', 'PPTX', 'PDF', 'ODT', 'ODS', 'ODP', 'RTF', 'CSV', 'HTML', 'MD', 'TXT', 'PNG', 'JPG'])
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(e, style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant, letterSpacing: 0.6)),
                  ),
              ],
            ),
          ]);

    return DropTarget(
      onDragEntered: (_) => setState(() => _hover = true),
      onDragExited: (_) => setState(() => _hover = false),
      onDragDone: _onDrop,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: _hover
              ? scheme.primaryContainer.withValues(alpha: 0.35)
              : Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(20),
        ),
        child: CustomPaint(
          painter: _DashedBorderPainter(color: color, radius: 20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: widget.onBrowse,
            child: Padding(
              padding: widget.compact
                  ? const EdgeInsets.symmetric(horizontal: 20, vertical: 14)
                  : const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
              child: Center(child: content),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter({required this.color, required this.radius});
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.8));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 8), paint);
        d += 14;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color;
}
