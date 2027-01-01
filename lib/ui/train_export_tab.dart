import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_ext_train.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'train_shared.dart';

class TrainExportTab extends StatefulWidget {
  final TextEditingController checkpointController;
  final TextEditingController outputDirController;

  const TrainExportTab({
    super.key,
    required this.checkpointController,
    required this.outputDirController,
  });

  @override
  State<TrainExportTab> createState() => _TrainExportTabState();
}

class _TrainExportTabState extends State<TrainExportTab> with AutomaticKeepAliveClientMixin {
  ExportStatus? _status;
  bool _loading = true;
  String? _error;
  Timer? _poll;
  bool _pollBusy = false;
  String? _lastOp;
  bool _lastOpInitialized = false;
  bool _busy = false;
  bool _cancelBusy = false;

  String _quant = 'Q4_K_M';
  String _kind = 'gguf';
  List<TrainCheckpointOption> _checkpoints = [];
  final List<String> _logLines = [];
  int _logCursor = 0;

  static const _quantOptions = [
    'Q2_K',
    'Q3_K_S',
    'Q3_K_M',
    'Q4_K_S',
    'Q4_K_M',
    'Q5_K_S',
    'Q5_K_M',
    'Q6_K',
    'Q8_0',
  ];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load(initial: true);
    _loadCheckpoints();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _loadCheckpoints() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final j = await api.exportCheckpoints();
      if (!mounted) return;
      setState(() => _checkpoints = extractCheckpointOptions(j));
    } catch (_) {}
  }

  Future<void> _load({bool initial = false, bool quiet = false}) async {
    if (_pollBusy) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    _pollBusy = true;
    try {
      final results = await Future.wait([
        api.exportStatus(),
        api.exportLogsSince(since: _logCursor > 0 ? _logCursor : null).catchError((_) => <String, dynamic>{'entries': const []}),
      ]);
      if (!mounted) return;
      final s = results[0] as ExportStatus;
      final logs = results[1] as Map<String, dynamic>;
      final newLines = <String>[];
      if (logs['entries'] is List) {
        for (final e in logs['entries'] as List) {
          if (e is Map) {
            final seq = e['seq'];
            if (seq is int && seq > _logCursor) _logCursor = seq;
            final line = (e['line'] ?? '').toString();
            if (line.trim().isNotEmpty) newLines.add(line);
          } else if (e != null) {
            newLines.add(e.toString());
          }
        }
      }
      if (logs['cursor'] is int && (logs['cursor'] as int) > _logCursor) {
        _logCursor = logs['cursor'] as int;
      }
      setState(() {
        _status = s;
        _loading = false;
        _error = null;
        if (newLines.isNotEmpty) {
          _logLines.addAll(newLines);
          if (_logLines.length > 150) _logLines.removeRange(0, _logLines.length - 150);
        }
      });

      if (!_lastOpInitialized) {
        // Never toast a stale export that finished before the page opened.
        _lastOpInitialized = true;
        _lastOp = s.lastOpId;
        return;
      }
      if (s.lastOpId != null && s.lastOpId != _lastOp && !s.active) {
        _lastOp = s.lastOpId;
        if (_lastOp != null) {
          toast(
            context,
            'Export ${s.lastOpStatus ?? 'finished'}${s.lastOpOutputPath != null ? ': ${s.lastOpOutputPath}' : ''}',
          );
        }
      }
    } catch (e) {
      if (!mounted) return;
      if (initial || !quiet) {
        setState(() {
          _loading = false;
          _error = e is StudioApiException ? e.message : e.toString();
        });
      }
    } finally {
      _pollBusy = false;
    }
  }

  Future<void> _pickCheckpoint() async {
    await _loadCheckpoints();
    if (!mounted) return;
    final filter = TextEditingController();
    final chosen = await showStudioSheet<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (sctx, setLocal) {
        final q = filter.text.trim().toLowerCase();
        final items = _checkpoints.where((c) => q.isEmpty || c.name.toLowerCase().contains(q) || c.group.toLowerCase().contains(q)).toList();
        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Pick a saved checkpoint', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              TextField(
                controller: filter,
                autofocus: false,
                onChanged: (_) => setLocal(() {}),
                decoration: const InputDecoration(isDense: true, hintText: 'Filter checkpoints…', prefixIcon: Icon(Icons.search_rounded, size: 19)),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: items.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: EmptyState(icon: Icons.inventory_2_outlined, title: 'No checkpoints found', message: 'Finish a training run first, or type a checkpoint path directly.'),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final c = items[i];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              c.loss != null ? '${c.group} · loss ${c.loss!.toStringAsFixed(3)}' : c.group,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.pop(ctx, c.path),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      }),
    );
    if (chosen != null && mounted) {
      setState(() {
        widget.checkpointController.text = chosen;
        if (widget.outputDirController.text.trim().isEmpty) {
          widget.outputDirController.text = '${chosen.replaceAll(RegExp(r'/checkpoint-\d+/?$'), '')}_export';
        }
      });
    }
  }

  Future<void> _start() async {
    final cp = widget.checkpointController.text.trim();
    if (cp.isEmpty) {
      toast(context, 'Pick or enter a checkpoint first');
      return;
    }
    final dir = widget.outputDirController.text.trim();
    if (dir.isEmpty) {
      toast(context, 'Enter an output folder');
      return;
    }
    if (dir == cp) {
      toast(context, 'Output folder must differ from the checkpoint folder');
      return;
    }
    final payload = <String, dynamic>{
      'op_id': 'mobexp${DateTime.now().millisecondsSinceEpoch}',
      'load': {'checkpoint_path': cp},
    };
    if (_kind == 'gguf') {
      payload['gguf'] = {
        'save_directory': dir,
        'quantization_method': _quant,
        'expected_checkpoint': cp,
      };
    } else if (_kind == 'merged') {
      payload['merged'] = [
        {
          'save_directory': dir,
          'format_type': '16-bit (FP16)',
          'expected_checkpoint': cp,
        }
      ];
    } else {
      payload['lora'] = {
        'save_directory': dir,
        'expected_checkpoint': cp,
      };
    }
    setState(() => _busy = true);
    try {
      await context.read<AppState>().api!.exportRun(payload);
      if (mounted) toast(context, 'Export started');
      await _load(quiet: true);
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelExport() async {
    setState(() => _cancelBusy = true);
    try {
      await context.read<AppState>().api!.exportCancel();
      if (mounted) toast(context, 'Export cancel requested');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Cancel failed: $e');
    } finally {
      if (mounted) {
        setState(() => _cancelBusy = false);
        _load(quiet: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _status == null) {
      return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: () => _load(initial: true)));
    }
    final s = _status;
    final scheme = context.colors;
    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          StudioCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(child: Text('Export status', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                    if (s?.active == true)
                      const StatusPill(label: 'Exporting', color: StudioColors.info, pulse: true)
                    else
                      StatusPill(label: 'Idle', color: scheme.outline),
                  ],
                ),
                const SizedBox(height: 10),
                KVRow('Checkpoint', s?.checkpoint?.isNotEmpty == true ? s!.checkpoint! : '—'),
                KVRow('Last op', s?.lastOpKind ?? '—'),
                KVRow('Result', s?.lastOpStatus ?? '—'),
                if (s?.lastOpOutputPath != null) KVRow('Output', s!.lastOpOutputPath!),
                if (s?.lastOpError != null) ...[
                  const SizedBox(height: 8),
                  ErrorBox(s!.lastOpError!),
                ],
                if (s?.active == true) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _cancelBusy ? null : _cancelExport,
                    icon: const Icon(Icons.close_rounded, size: 17, color: StudioColors.danger),
                    label: Text(_cancelBusy ? 'Cancelling…' : 'Cancel export', style: const TextStyle(color: StudioColors.danger)),
                  ),
                ],
              ],
            ),
          ),
          if (_logLines.isNotEmpty) ...[
            const SectionHeader('Export logs'),
            StudioCard(
              padding: const EdgeInsets.all(12),
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: context.isDark ? const Color(0xFF111111) : const Color(0xFFF2F2F0),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _logLines.join('\n'),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.35),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          const SectionHeader('New export'),
          StudioCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                TextField(
                  controller: widget.checkpointController,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Checkpoint path',
                    hintText: 'Pick a saved checkpoint or type a server path',
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.folder_special_outlined, size: 20),
                      tooltip: 'Pick from saved checkpoints (${_checkpoints.length})',
                      onPressed: _pickCheckpoint,
                    ),
                  ),
                ),
                if (_checkpoints.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _pickCheckpoint,
                      icon: const Icon(Icons.list_rounded, size: 16),
                      label: Text('Browse ${_checkpoints.length} saved checkpoints'),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _kind,
                  decoration: const InputDecoration(labelText: 'Format'),
                  items: const [
                    DropdownMenuItem(value: 'gguf', child: Text('GGUF (llama.cpp · LM Studio · Ollama)', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'merged', child: Text('Merged safetensors (16-bit FP16)', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'lora', child: Text('LoRA adapter only')),
                  ],
                  onChanged: (v) => setState(() => _kind = v ?? 'gguf'),
                ),
                const SizedBox(height: 10),
                if (_kind == 'gguf') ...[
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _quant,
                    decoration: const InputDecoration(labelText: 'Quantization'),
                    items: [
                      for (final q in _quantOptions) DropdownMenuItem(value: q, child: Text(q)),
                    ],
                    onChanged: (v) => setState(() => _quant = v ?? 'Q4_K_M'),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: widget.outputDirController,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Output folder on the server',
                    hintText: '/Users/you/models/my-export',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (_busy || s?.active == true) ? null : _start,
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.ios_share_rounded, size: 18),
              label: Text(s?.active == true ? 'An export is running…' : 'Start export'),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Exports run on your Studio server. Hugging Face uploads stay off on mobile.',
            style: TextStyle(fontSize: 11.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
        ],
      ),
    );
  }
}
