import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_ext_train.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'train_shared.dart';

class TrainHistoryTab extends StatefulWidget {
  final void Function(String checkpointPath) onExportCheckpoint;
  final void Function(Map<String, dynamic> config) onRerunConfig;
  final VoidCallback? onOpenNewRun;
  final VoidCallback? onResumed;

  const TrainHistoryTab({
    super.key,
    required this.onExportCheckpoint,
    required this.onRerunConfig,
    this.onOpenNewRun,
    this.onResumed,
  });

  @override
  State<TrainHistoryTab> createState() => _TrainHistoryTabState();
}

class _TrainHistoryTabState extends State<TrainHistoryTab> with AutomaticKeepAliveClientMixin {
  List<TrainRun> _runs = [];
  bool _loading = true;
  String? _error;
  String _filter = 'all';
  final TextEditingController _search = TextEditingController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    if (!_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final r = await api.allTrainRuns(pageSize: 100, maxRuns: 1000);
      if (!mounted) return;
      setState(() {
        _runs = r;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  List<TrainRun> get _visible {
    final q = _search.text.trim().toLowerCase();
    return _runs.where((r) {
      switch (_filter) {
        case 'running':
          if (!r.isRunning) return false;
          break;
        case 'completed':
          if (!r.isDone) return false;
          break;
        case 'error':
          if (!r.isError) return false;
          break;
      }
      if (q.isEmpty) return true;
      return r.modelName.toLowerCase().contains(q) ||
          r.projectName.toLowerCase().contains(q) ||
          r.displayName.toLowerCase().contains(q) ||
          r.errorMessage.toLowerCase().contains(q);
    }).toList();
  }

  Color _statusColor(String s) {
    if (s == 'completed' || s == 'finished') return StudioColors.success;
    if (s == 'running' || s == 'starting' || s == 'queued') return StudioColors.info;
    if (s == 'error' || s == 'failed') return StudioColors.danger;
    return StudioColors.warning;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading && _runs.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null && _runs.isEmpty) {
      return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _load));
    }
    final shown = _visible;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search runs by model, project or error…',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() => _search.clear()),
                    ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final entry in const [
                        ('all', 'All'),
                        ('running', 'Running'),
                        ('completed', 'Completed'),
                        ('error', 'Errors'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(entry.$2),
                            selected: _filter == entry.$1,
                            onSelected: (_) => setState(() => _filter = entry.$1),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Refresh runs',
                onPressed: _load,
                icon: _loading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    children: [
                      const SizedBox(height: 60),
                      EmptyState(
                        icon: Icons.history_rounded,
                        title: _runs.isEmpty ? 'No training runs yet' : 'No matching runs',
                        message: _runs.isEmpty ? 'Runs you start will be listed here with their loss curves.' : 'Try clearing the search or filter.',
                      ),
                      if (_runs.isEmpty && widget.onOpenNewRun != null)
                        Center(
                          child: FilledButton.icon(
                            onPressed: widget.onOpenNewRun,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('New run'),
                          ),
                        ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    itemCount: shown.length,
                    itemBuilder: (ctx, i) {
                      final r = shown[i];
                      final c = _statusColor(r.status);
                      final title = r.displayName.isNotEmpty
                          ? r.displayName
                          : (r.projectName.isNotEmpty ? r.projectName : r.modelName);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: StudioCard(
                          onTap: () => _showRun(r),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title.isEmpty ? 'Training run' : title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  StatusPill(label: r.status, color: c),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                r.modelName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                              ),
                              if (r.lossSparkline.length > 2) ...[
                                const SizedBox(height: 10),
                                SparkChart(values: r.lossSparkline, height: 46, color: c),
                              ],
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  _miniStat('steps', r.totalSteps > 0 ? '${r.finalStep}/${r.totalSteps}' : '—'),
                                  _miniStat('loss', r.finalLoss == null ? '—' : r.finalLoss!.toStringAsFixed(4)),
                                  _miniStat('time', r.durationSeconds > 0 ? Fmt.duration(r.durationSeconds) : '—'),
                                  _miniStat('date', formatTrainTimestamp(r.startedAt).substring(0, 10)),
                                ],
                              ),
                              if (r.errorMessage.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(r.errorMessage,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11.5, color: StudioColors.danger)),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _miniStat(String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
          Text(label, style: TextStyle(fontSize: 10.5, color: context.colors.onSurface.withValues(alpha: 0.5))),
        ],
      ),
    );
  }

  void _showRun(TrainRun r) {
    final api = context.read<AppState>().api;
    showStudioSheet<void>(
      context: context,
      builder: (_) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
          child: FutureBuilder<Map<String, dynamic>>(
            future: api?.trainRunDetail(r.id),
            builder: (ctx, snap) {
              final detail = snap.data ?? const <String, dynamic>{};
              final cfg = detail['config'] is Map
                  ? Map<String, dynamic>.from(detail['config'] as Map)
                  : <String, dynamic>{};
              final metrics = detail['metrics'] is Map
                  ? Map<String, dynamic>.from(detail['metrics'] as Map)
                  : <String, dynamic>{};
              List<double> series(String k) => metrics[k] is List
                  ? [for (final v in metrics[k] as List) if (v is num) v.toDouble()]
                  : const <double>[];
              final lossSeries = series('loss_history').isNotEmpty ? series('loss_history') : r.lossSparkline;
              final lrSeries = series('lr_history');
              final evalLoss = series('eval_loss_history');

              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.projectName.isNotEmpty ? r.projectName : r.modelName,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        StatusPill(label: r.status, color: _statusColor(r.status)),
                        if (r.canResume)
                          const StatusPill(label: 'Resumable', color: StudioColors.success),
                      ],
                    ),
                    if (snap.connectionState == ConnectionState.waiting)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: LinearProgressIndicator(),
                      ),
                    const SizedBox(height: 10),
                    KVRow('Model', r.modelName),
                    if (cfg['training_type'] != null) KVRow('Method', cfg['training_type'].toString()),
                    if (cfg['learning_rate'] != null) KVRow('Learning rate', cfg['learning_rate'].toString()),
                    if (cfg['batch_size'] != null)
                      KVRow('Batch', '${cfg['batch_size']} × accum ${cfg['gradient_accumulation_steps'] ?? 1}'),
                    if (cfg['lora_r'] != null) KVRow('LoRA rank / alpha', '${cfg['lora_r']} / ${cfg['lora_alpha']}'),
                    if (cfg['max_seq_length'] != null) KVRow('Seq length', '${cfg['max_seq_length']}'),
                    if (cfg['num_epochs'] != null) KVRow('Epochs', '${cfg['num_epochs']}'),
                    if (cfg['optim'] != null) KVRow('Optimizer', '${cfg['optim']}'),
                    KVRow('Dataset', r.datasetName.isEmpty ? '—' : r.datasetName),
                    KVRow('Run id', r.id),
                    KVRow('Started', formatTrainTimestamp(r.startedAt)),
                    KVRow('Ended', r.endedAt.isEmpty ? '—' : formatTrainTimestamp(r.endedAt)),
                    KVRow('Steps', '${r.finalStep} / ${r.totalSteps}'),
                    KVRow('Final loss', r.finalLoss == null ? '—' : r.finalLoss!.toStringAsFixed(4)),
                    KVRow('Duration', r.durationSeconds > 0 ? Fmt.duration(r.durationSeconds) : '—'),
                    if (r.gpuPeakGb > 0) KVRow('Peak GPU memory', '${r.gpuPeakGb.toStringAsFixed(1)} GB'),
                    if (r.errorMessage.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      ErrorBox(r.errorMessage),
                    ],
                    if (!r.canResume && r.resumeBlockedReason.isNotEmpty && r.isError) ...[
                      const SizedBox(height: 8),
                      Text('Resume unavailable: ${r.resumeBlockedReason}',
                          style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55))),
                    ],
                    if (lossSeries.length > 1) ...[
                      const SizedBox(height: 14),
                      const Text('Loss curve', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SparkChart(values: lossSeries, height: 120, showDots: lossSeries.length < 30),
                    ],
                    if (lrSeries.length > 1) ...[
                      const SizedBox(height: 12),
                      const Text('Learning rate', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SparkChart(values: lrSeries, height: 90, color: StudioColors.info),
                    ],
                    if (evalLoss.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text('Eval loss', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SparkChart(values: evalLoss, height: 90, color: StudioColors.success),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: cfg.isEmpty
                              ? null
                              : () {
                                  Navigator.of(ctx).pop();
                                  widget.onRerunConfig(cleanRunConfigForDraft(cfg));
                                },
                          icon: const Icon(Icons.content_copy_rounded, size: 17),
                          label: const Text('Use in New run'),
                        ),
                        if (r.outputDir.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              widget.onExportCheckpoint(r.outputDir);
                            },
                            icon: const Icon(Icons.ios_share_rounded, size: 17),
                            label: const Text('Export…'),
                          ),
                        if (r.canResume)
                          FilledButton.icon(
                            onPressed: cfg.isEmpty ? null : () => _resumeRun(ctx, r, cfg),
                            icon: const Icon(Icons.play_arrow_rounded, size: 18),
                            label: const Text('Resume'),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _resumeRun(BuildContext sheetCtx, TrainRun run, Map<String, dynamic> cfg) async {
    final ok = await showDialog<bool>(
      context: sheetCtx,
      builder: (dctx) => AlertDialog(
        title: const Text('Resume this run?'),
        content: const Text('Training continues from this run’s last saved checkpoint using its original dataset and settings.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dctx, true), child: const Text('Resume')),
        ],
      ),
    );
    if (ok != true || !mounted || !sheetCtx.mounted) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    final draft = cleanRunConfigForDraft(cfg);
    // Resume continues from the run's own checkpoint directory (a server ref or path).
    final outDir = run.outputDir.isNotEmpty ? run.outputDir : (cfg['output_dir']?.toString() ?? '');
    if (outDir.isNotEmpty) draft['resume_from_checkpoint'] = outDir;
    try {
      await api.startTrainingChecked(draft);
      if (mounted) {
        if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
        toast(context, 'Resuming training — watch the Live tab');
        widget.onResumed?.call();
      }
    } catch (e) {
      if (mounted) {
        toast(sheetCtx.mounted ? sheetCtx : context, e is StudioApiException ? e.message : 'Could not resume: $e');
      }
    }
  }
}
