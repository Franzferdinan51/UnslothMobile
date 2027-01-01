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

class TrainLiveTab extends StatefulWidget {
  final ValueNotifier<int>? refreshTick;
  final VoidCallback? onOpenNewRun;
  final VoidCallback? onOpenHistory;

  const TrainLiveTab({super.key, this.refreshTick, this.onOpenNewRun, this.onOpenHistory});

  @override
  State<TrainLiveTab> createState() => _TrainLiveTabState();
}

class _TrainLiveTabState extends State<TrainLiveTab> {
  TrainStatus? _status;
  TrainMetrics? _metrics;
  Map<String, dynamic>? _hardware;
  TrainRun? _latestRun;
  bool _loading = true;
  String? _error;
  Timer? _poll;
  bool _tickBusy = false;
  bool _stopping = false;
  bool _resetting = false;

  @override
  void initState() {
    super.initState();
    widget.refreshTick?.addListener(_onExternalRefresh);
    _tick();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _tick(quiet: true));
  }

  @override
  void didUpdateWidget(covariant TrainLiveTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      oldWidget.refreshTick?.removeListener(_onExternalRefresh);
      widget.refreshTick?.addListener(_onExternalRefresh);
    }
  }

  void _onExternalRefresh() {
    _tick();
  }

  @override
  void dispose() {
    _poll?.cancel();
    widget.refreshTick?.removeListener(_onExternalRefresh);
    super.dispose();
  }

  Future<void> _tick({bool quiet = false}) async {
    if (_tickBusy) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    _tickBusy = true;
    try {
      final results = await Future.wait([
        api.trainStatus(),
        api.trainHardware().catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      final st = results[0] as TrainStatus;
      final hw = results[1] as Map<String, dynamic>;

      TrainMetrics? mt;
      if (st.running || st.phase != 'idle') {
        try {
          mt = await api.trainMetrics();
        } catch (_) {
          mt = _metrics;
        }
      }
      if (!mounted) return;
      final wasRunning = _status?.running ?? false;
      setState(() {
        _status = st;
        if (mt != null && !mt.isEmpty) _metrics = mt;
        _hardware = hw.isEmpty ? _hardware : hw;
        _loading = false;
        _error = null;
      });
      if (wasRunning && !st.running) {
        TrainMetrics? m;
        try {
          m = await api.trainMetrics();
        } catch (_) {}
        TrainRun? last;
        try {
          final runs = await api.allTrainRuns(pageSize: 5, maxRuns: 5);
          last = runs.isNotEmpty ? runs.first : null;
        } catch (_) {}
        if (mounted) {
          setState(() {
            if (m != null && m.loss.isNotEmpty) _metrics = m;
            if (last != null) _latestRun = last;
          });
        }
      } else if (!st.running && _latestRun == null) {
        try {
          final runs = await api.allTrainRuns(pageSize: 5, maxRuns: 5);
          if (mounted && runs.isNotEmpty) setState(() => _latestRun = runs.first);
        } catch (_) {}
      }
    } catch (e) {
      if (!mounted) return;
      if (!quiet || _status == null) {
        setState(() {
          _loading = false;
          _error = e is StudioApiException ? e.message : e.toString();
        });
      }
    } finally {
      _tickBusy = false;
    }
  }

  Future<void> _stop() async {
    final st = _status;
    if (st == null) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Stop training?'),
        content: const Text('Stop and save keeps a checkpoint you can resume from. Cancel discards the run.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'keep'), child: const Text('Keep going')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: const Text('Cancel run')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Stop and save')),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'keep') return;
    setState(() => _stopping = true);
    final api = context.read<AppState>().api!;
    try {
      await api.stopTraining(save: choice == 'save', jobId: st.jobId);
      if (mounted) toast(context, choice == 'save' ? 'Stopping and saving a checkpoint…' : 'Cancelling the run…');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Stop failed: $e');
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
    await _tick();
  }

  Future<void> _resetState() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset training state?'),
        content: const Text('Use this only if a run ended or crashed but Studio still shows a busy state. Does not delete checkpoints.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset state')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _resetting = true);
    try {
      await context.read<AppState>().api!.resetTrainingState();
      if (mounted) toast(context, 'Training state reset');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Reset failed: $e');
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
    await _tick();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _status == null) {
      return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _tick));
    }
    final st = _status;
    final activeOrEnding = st != null && (st.running || st.phase != 'idle');

    if (st == null || (!activeOrEnding)) {
      return RefreshIndicator(
        onRefresh: _tick,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
          children: [
            EmptyState(
              icon: Icons.bolt_rounded,
              title: 'No training running',
              message: 'Training runs started here or on Studio desktop show up live on this tab.',
            ),
            if (widget.onOpenNewRun != null) ...[
              Center(
                child: FilledButton.icon(
                  onPressed: widget.onOpenNewRun,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Start a new run'),
                ),
              ),
            ],
            if (_latestRun != null) ...[
              const SizedBox(height: 8),
              _latestRunCard(_latestRun!),
            ],
            if (_metrics != null && !_metrics!.isEmpty) ...[
              const SectionHeader('Last live metrics'),
              StudioCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Training loss', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    SparkChart(values: _metrics!.loss, height: 120),
                  ],
                ),
              ),
            ],
            _hardwareCard(compact: true),
          ],
        ),
      );
    }

    final s = st;
    final m = _metrics;
    final running = s.running;
    final color = s.phase == 'training'
        ? StudioColors.success
        : s.phase == 'error'
            ? StudioColors.danger
            : running
                ? StudioColors.info
                : StudioColors.warning;
    final loadPct = s.loadProgress != null && s.loadProgress! > 0
        ? (s.loadProgress! > 1 ? s.loadProgress! / 100 : s.loadProgress!).clamp(0.0, 1.0)
        : null;

    return RefreshIndicator(
      onRefresh: _tick,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          if (_error != null) ...[
            ErrorBox(_error!),
            const SizedBox(height: 10),
          ],
          StudioCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusPill(label: _phaseLabel(s.phase), color: color, pulse: running),
                    if (s.running || s.phase == 'error' || s.phase == 'stopping')
                      OutlinedButton.icon(
                        onPressed: _stopping ? null : _stop,
                        icon: const Icon(Icons.stop_circle_outlined, size: 17, color: StudioColors.danger),
                        label: Text(_stopping ? 'Stopping…' : 'Stop', style: const TextStyle(color: StudioColors.danger)),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          side: BorderSide(color: StudioColors.danger.withValues(alpha: 0.4)),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: _resetting ? null : _resetState,
                      icon: const Icon(Icons.restart_alt_rounded, size: 17),
                      label: Text(_resetting ? 'Resetting…' : 'Reset', style: const TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 10)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  s.modelName.isEmpty ? 'Training run' : s.modelName,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (s.message.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(s.message, style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.6))),
                ],
                if (loadPct != null && s.phase != 'training') ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.loadStage.isNotEmpty ? s.loadStage : 'Loading model / preparing',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text('${(loadPct * 100).toStringAsFixed(0)}%', style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  StudioBar(value: loadPct, height: 7, color: StudioColors.info),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text('Epoch ${s.epoch.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text(
                      s.totalSteps > 0 ? '${s.step} / ${s.totalSteps} steps' : (running ? 'Preparing…' : ''),
                      style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.6)),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                StudioBar(value: s.progress, height: 9, color: color),
                const SizedBox(height: 6),
                Text('${(s.progress * 100).toStringAsFixed(1)}%',
                    style: TextStyle(fontSize: 11.5, color: context.colors.onSurface.withValues(alpha: 0.5))),
                if (s.error != null && s.error!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ErrorBox(s.error!),
                ],
                if (s.warnings.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: StudioColors.warning.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final w in s.warnings)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(w, style: const TextStyle(fontSize: 12, color: StudioColors.warning)),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TrainMetricChip(label: 'Loss', value: s.loss == null ? '—' : s.loss!.toStringAsFixed(4)),
                    TrainMetricChip(label: 'LR', value: Fmt.sci(s.learningRate)),
                    TrainMetricChip(label: 'Elapsed', value: s.elapsedSeconds == null ? '—' : Fmt.duration(s.elapsedSeconds!)),
                    TrainMetricChip(label: 'ETA', value: s.etaSeconds == null ? '—' : Fmt.duration(s.etaSeconds!)),
                  ],
                ),
              ],
            ),
          ),
          if (m != null && !m.isEmpty) ...[
            const SectionHeader('Training loss'),
            StudioCard(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SparkChart(values: m.loss, height: 150, showDots: m.loss.length < 40),
              ),
            ),
            if (m.lr.isNotEmpty) ...[
              const SectionHeader('Learning rate'),
              StudioCard(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SparkChart(values: m.lr, height: 110, color: StudioColors.info),
                ),
              ),
            ],
            if (m.gradNorm.isNotEmpty) ...[
              const SectionHeader('Gradient norm'),
              StudioCard(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SparkChart(values: m.gradNorm, height: 110, color: StudioColors.warning),
                ),
              ),
            ],
          ],
          if (s.outputDir.isNotEmpty) ...[
            const SectionHeader('Output'),
            StudioCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  KVRow('Checkpoint folder', s.outputDir),
                  if (widget.onOpenHistory != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: widget.onOpenHistory,
                          icon: const Icon(Icons.history_rounded, size: 17),
                          label: const Text('Open in History'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          _hardwareCard(compact: false),
        ],
      ),
    );
  }

  Widget _latestRunCard(TrainRun r) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: StudioCard(
        onTap: widget.onOpenHistory,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    r.projectName.isNotEmpty ? r.projectName : r.modelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
                StatusPill(label: r.status, color: r.isDone ? StudioColors.success : (r.isError ? StudioColors.danger : StudioColors.info)),
              ],
            ),
            const SizedBox(height: 4),
            Text('Latest run · ${formatTrainTimestamp(r.startedAt)}',
                style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55))),
            if (r.lossSparkline.length > 2) ...[
              const SizedBox(height: 10),
              SparkChart(values: r.lossSparkline, height: 56, color: context.colors.primary),
            ],
          ],
        ),
      ),
    );
  }

  Widget _hardwareCard({required bool compact}) {
    final hw = _hardware;
    if (hw == null || hw['available'] != true) return const SizedBox.shrink();
    double? numVal(String k) {
      final v = hw[k];
      return v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    }

    final temp = numVal('temperature_c');
    final util = numVal('gpu_utilization_pct');
    final vramUsed = numVal('vram_used_gb');
    final vramTotal = numVal('vram_total_gb');
    final power = numVal('power_draw_w');
    final backend = (hw['backend'] ?? '').toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader('Hardware${backend.isEmpty ? '' : ' · ${backend.toUpperCase()}' }'),
        StudioCard(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (util != null) TrainMetricChip(label: 'GPU util', value: '${util.toStringAsFixed(0)}%'),
              if (temp != null) TrainMetricChip(label: 'Temp', value: '${temp.toStringAsFixed(0)}°C'),
              if (vramUsed != null)
                TrainMetricChip(
                  label: compact ? 'Memory' : 'Memory used',
                  value: vramTotal != null && vramTotal > 0 ? '${vramUsed.toStringAsFixed(1)} / ${vramTotal.toStringAsFixed(0)} GB' : '${vramUsed.toStringAsFixed(1)} GB',
                ),
              if (power != null) TrainMetricChip(label: 'Power', value: '${power.toStringAsFixed(0)} W'),
            ],
          ),
        ),
      ],
    );
  }

  String _phaseLabel(String phase) {
    switch (phase) {
      case 'training':
        return 'Training';
      case 'error':
        return 'Error';
      case 'stopping':
      case 'stopped':
        return 'Stopped';
      case 'completed':
        return 'Completed';
      case 'idle':
        return 'Idle';
      default:
        return phase.isEmpty ? 'Idle' : phase[0].toUpperCase() + phase.substring(1);
    }
  }
}
