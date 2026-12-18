import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/jobs.dart';
import '../../app/scope.dart';
import '../../app/strings.dart';
import '../../core/formats.dart';
import '../../core/pipeline.dart';
import '../../services/converter_service.dart';
import '../../services/output/file_output.dart';
import '../format_style.dart';
import '../shell.dart';
import '../widgets/drop_zone.dart';
import '../widgets/preview_dialog.dart';
import '../widgets/target_picker.dart';

class ConvertPage extends StatelessWidget {
  const ConvertPage({super.key});

  static const _quick = [
    (DocFormat.docx, DocFormat.pdf),
    (DocFormat.pdf, DocFormat.docx),
    (DocFormat.xlsx, DocFormat.pdf),
    (DocFormat.pptx, DocFormat.pdf),
    (DocFormat.xlsx, DocFormat.csv),
    (DocFormat.csv, DocFormat.xlsx),
    (DocFormat.odt, DocFormat.docx),
    (DocFormat.docx, DocFormat.odt),
    (DocFormat.image, DocFormat.docx),
    (DocFormat.image, DocFormat.txt),
    (DocFormat.pdf, DocFormat.image),
    (DocFormat.md, DocFormat.docx),
    (DocFormat.docx, DocFormat.pptx),
  ];

  Future<void> _pick(BuildContext context, {DocFormat? from, DocFormat? to}) async {
    final jobs = AppScope.of(context).jobs;
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: from == null
            ? [...DocFormat.allExtensions, ...legacyFormats.keys]
            : [...from.aliases, ...legacyFormats.entries.where((e) => e.value == from).map((e) => e.key)],
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.errorPrefix('$e'))));
      return;
    }
    if (picked.isEmpty) return;
    final files = <(String, Uint8List)>[];
    for (final f in picked) {
      files.add((f.name, await f.readAsBytes()));
    }
    if (to != null) jobs.presetTarget = to;
    _add(messenger, s, jobs, files);
  }

  static void _add(ScaffoldMessengerState messenger, S s, JobsController jobs, List<(String, Uint8List)> files) {
    final rejected = jobs.addFiles(files);
    if (rejected.isNotEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(s.unsupportedFiles(rejected.join(', ')))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final jobs = AppScope.of(context).jobs;
    return ListenableBuilder(
      listenable: jobs,
      builder: (context, _) {
        final hasJobs = jobs.jobs.isNotEmpty;
        return PageFrame(
          title: s.appName,
          subtitle: s.tagline,
          trailing: MediaQuery.sizeOf(context).width >= 600 ? const _PrivacyBadge() : null,
          children: [
            DropZone(
              compact: hasJobs,
              onBrowse: () => _pick(context),
              onFiles: (files) => _add(ScaffoldMessenger.of(context), s, jobs, files),
            ),
            if (!hasJobs) ...[
              const SizedBox(height: 28),
              Text(s.quickActions, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              // An even grid: equal widths, as many columns as fit.
              LayoutBuilder(builder: (context, constraints) {
                const gap = 10.0;
                final cols = (constraints.maxWidth / 240).floor().clamp(1, 4);
                final width = (constraints.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(spacing: gap, runSpacing: gap, children: [
                  for (final (from, to) in _quick)
                    SizedBox(
                      width: width,
                      child: _QuickAction(from: from, to: to, onTap: () => _pick(context, from: from, to: to)),
                    ),
                ]);
              }),
            ],
            if (hasJobs) ...[
              const SizedBox(height: 16),
              _Toolbar(jobs: jobs),
              if (jobs.mergedOutput != null || jobs.mergedError != null) ...[
                const SizedBox(height: 12),
                _MergedCard(jobs: jobs),
              ],
              const SizedBox(height: 12),
              for (final job in jobs.jobs) ...[
                _JobTile(key: ValueKey(job.id), job: job, jobs: jobs),
                const SizedBox(height: 10),
              ],
            ],
          ],
        );
      },
    );
  }
}

class _PrivacyBadge extends StatelessWidget {
  const _PrivacyBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: 16, top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF2E7D32).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.lock_outline, size: 16, color: Color(0xFF2E7D32)),
        const SizedBox(width: 6),
        Text(S.of(context).privacyBadge,
            style: TextStyle(color: scheme.brightness == Brightness.dark ? const Color(0xFF81C784) : const Color(0xFF2E7D32),
                fontWeight: FontWeight.w700, fontSize: 13)),
      ]),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.from, required this.to, required this.onTap});
  final DocFormat from;
  final DocFormat to;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Theme.of(context).cardTheme.color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(children: [
            FormatBadge(format: from, size: 26),
            const SizedBox(width: 6),
            FormatBadge(format: to, size: 26),
            const SizedBox(width: 12),
            Expanded(
              child: Text('${from.label} → ${to.label}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.jobs});
  final JobsController jobs;

  Future<void> _saveAll(BuildContext context) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final outputs = jobs.outputs;
    if (outputs.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(s.nothingToSave)));
      return;
    }
    try {
      final where = outputs.length == 1
          ? await FileOutput.save(outputs.first.$1, outputs.first.$2, 'application/octet-stream',
              directory: AppScope.of(context).settings.outputDir)
          : await FileOutput.saveMany(outputs, directory: AppScope.of(context).settings.outputDir);
      messenger.showSnackBar(SnackBar(content: Text(where == null ? s.saveCancelled : s.savedTo(where))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.errorPrefix('$e'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final total = jobs.jobs.length;
    final done = jobs.doneCount;
    final canMerge = total > 1;
    final hasOutputs = jobs.outputs.isNotEmpty;

    final controls = Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(s.convertAllTo, style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(width: 10),
          TargetPicker(
            value: jobs.bulkTarget,
            hint: '…',
            enabled: !jobs.busy,
            onChanged: jobs.setBulkTarget,
          ),
        ]),
        if (canMerge)
          Tooltip(
            message: s.mergeHint,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Switch(value: jobs.merge, onChanged: jobs.busy ? null : jobs.setMerge),
              const SizedBox(width: 4),
              Text(s.mergeIntoOne),
            ]),
          ),
      ],
    );

    final buttons = Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.end, children: [
      TextButton.icon(
        onPressed: jobs.busy ? null : jobs.clear,
        icon: const Icon(Icons.delete_sweep_outlined),
        label: Text(s.clearAll),
      ),
      if (hasOutputs)
        OutlinedButton.icon(
          onPressed: jobs.busy ? null : () => _saveAll(context),
          icon: const Icon(Icons.download_rounded),
          label: Text(s.saveAll),
        ),
      FilledButton.icon(
        onPressed: jobs.busy ? null : jobs.convertAll,
        icon: jobs.busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            : const Icon(Icons.bolt_rounded),
        label: Text(jobs.merge && canMerge ? s.mergeIntoOne : s.convertAll),
      ),
    ]);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(s.filesCount(total), style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(width: 12),
            if (done > 0)
              Text(s.doneCount(done, total), style: text.bodySmall?.copyWith(color: scheme.outline)),
          ]),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, c) {
            if (c.maxWidth < 720) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                controls,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: buttons),
              ]);
            }
            return Row(children: [Expanded(child: controls), buttons]);
          }),
          if (jobs.busy) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: total == 0 || jobs.merge ? null : done / total, minHeight: 6),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Save / share buttons for a finished output.
class _OutputActions extends StatelessWidget {
  const _OutputActions({required this.output});
  final ConversionOutput output;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (FileOutput.canShare)
        IconButton(
          tooltip: s.share,
          onPressed: () => FileOutput.share(output.fileName, output.bytes, output.mime),
          icon: const Icon(Icons.ios_share_rounded),
        ),
      FilledButton.tonalIcon(
        onPressed: () => _save(context),
        icon: const Icon(Icons.download_rounded, size: 20),
        label: Text(s.save),
        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
      ),
    ]);
  }

  Future<void> _save(BuildContext context) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final where = await FileOutput.save(output.fileName, output.bytes, output.mime,
          directory: AppScope.of(context).settings.outputDir);
      messenger.showSnackBar(SnackBar(content: Text(where == null ? s.saveCancelled : s.savedTo(where))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.errorPrefix('$e'))));
    }
  }
}

class _MergedCard extends StatelessWidget {
  const _MergedCard({required this.jobs});
  final JobsController jobs;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final out = jobs.mergedOutput;
    final target = jobs.bulkTarget ?? jobs.jobs.first.target;
    return Card(
      color: scheme.primaryContainer.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          FormatBadge(format: target, size: 40),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.mergedResult, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                out != null ? '${out.fileName} · ${formatBytes(out.bytes.length)}' : s.errorPrefix(jobs.mergedError ?? ''),
                style: TextStyle(color: out != null ? scheme.onSurfaceVariant : scheme.error),
              ),
            ]),
          ),
          if (out != null) _OutputActions(output: out),
        ]),
      ),
    );
  }
}

class _JobTile extends StatelessWidget {
  const _JobTile({super.key, required this.job, required this.jobs});
  final FileJob job;
  final JobsController jobs;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final converting = job.status == JobStatus.converting;

    final info = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(job.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 3),
      _statusLine(context, s, scheme, text),
    ]);

    final picker = Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.arrow_forward_rounded, size: 18, color: scheme.outline),
      const SizedBox(width: 8),
      TargetPicker(
        value: job.target,
        exclude: job.legacy ? null : job.source,
        enabled: !converting && !jobs.busy,
        onChanged: (f) => jobs.setTarget(job, f),
      ),
    ]);

    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      if (job.status == JobStatus.done && job.output != null && !jobs.merge)
        _OutputActions(output: job.output!)
      else if (job.status == JobStatus.ready || job.status == JobStatus.failed)
        OutlinedButton(
          onPressed: jobs.busy ? null : () => jobs.convertOne(job),
          child: Text(job.status == JobStatus.failed ? s.retry : s.convert),
        ),
      PopupMenuButton<String>(
        tooltip: '',
        icon: const Icon(Icons.more_vert),
        onSelected: (v) {
          if (v == 'preview') showPreview(context, job);
          if (v == 'remove') jobs.remove(job);
        },
        itemBuilder: (_) => [
          PopupMenuItem(value: 'preview', child: ListTile(leading: const Icon(Icons.visibility_outlined), title: Text(s.preview), contentPadding: EdgeInsets.zero)),
          PopupMenuItem(
            value: 'remove',
            enabled: !converting,
            child: ListTile(leading: const Icon(Icons.close), title: Text(s.remove), contentPadding: EdgeInsets.zero),
          ),
        ],
      ),
    ]);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: LayoutBuilder(builder: (context, c) {
            final badge = FormatBadge(format: job.source, label: job.sourceExtension, size: 38);
            if (c.maxWidth < 640) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [badge, const SizedBox(width: 14), Expanded(child: info)]),
                const SizedBox(height: 12),
                Row(children: [picker, const Spacer(), actions]),
              ]);
            }
            return Row(children: [
              badge,
              const SizedBox(width: 14),
              Expanded(child: info),
              const SizedBox(width: 12),
              SizedBox(width: 200, child: picker),
              const SizedBox(width: 8),
              SizedBox(width: 190, child: Align(alignment: Alignment.centerRight, child: actions)),
            ]);
          }),
        ),
        if (converting) const LinearProgressIndicator(minHeight: 3),
      ]),
    );
  }

  Widget _statusLine(BuildContext context, S s, ColorScheme scheme, TextTheme text) {
    final small = text.bodySmall;
    switch (job.status) {
      case JobStatus.ready:
        return Text(
          job.legacy ? '${formatBytes(job.size)} · ${s.legacyNeedsLo}' : '${formatBytes(job.size)} · ${s.ready}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: small?.copyWith(color: scheme.onSurfaceVariant),
        );
      case JobStatus.converting:
        return Text('${formatBytes(job.size)} · ${job.source == DocFormat.image ? s.recognizing : s.converting}',
            style: small?.copyWith(color: scheme.primary));
      case JobStatus.failed:
        return Text(s.errorPrefix(job.error ?? ''),
            maxLines: 2, overflow: TextOverflow.ellipsis, style: small?.copyWith(color: scheme.error));
      case JobStatus.done:
        final out = job.output;
        final ok = scheme.brightness == Brightness.dark ? const Color(0xFF81C784) : const Color(0xFF2E7D32);
        final notes = out?.notes ?? const [];
        return Row(children: [
          Icon(Icons.check_circle_rounded, size: 15, color: ok),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              [
                if (out != null) formatBytes(out.bytes.length),
                if (job.elapsed != null) '${(job.elapsed!.inMilliseconds / 1000).toStringAsFixed(1)} s',
                if (out != null) s.viaEngine(out.engine),
                if (job.savedPath != null) s.savedTo(job.savedPath!),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small?.copyWith(color: ok, fontWeight: FontWeight.w600),
            ),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: notes.map(s.caveat).join('\n'),
              child: Icon(Icons.info_outline, size: 15, color: scheme.outline),
            ),
          ],
        ]);
    }
  }
}
