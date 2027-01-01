import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/model_picker.dart';

class TrainPage extends StatefulWidget {
  const TrainPage({super.key});

  @override
  State<TrainPage> createState() => _TrainPageState();
}

class _TrainPageState extends State<TrainPage> with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Train'),
        bottom: TabBar(
          controller: _tabs,
          indicatorSize: TabBarIndicatorSize.label,
          dividerColor: Colors.transparent,
          labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          unselectedLabelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          tabs: const [
            Tab(text: 'Live'),
            Tab(text: 'History'),
            Tab(text: 'New run'),
            Tab(text: 'Export'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: const [
          _LiveTab(),
          _HistoryTab(),
          _NewRunTab(),
          _ExportTab(),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Live training
// -----------------------------------------------------------------------------

class _LiveTab extends StatefulWidget {
  const _LiveTab();

  @override
  State<_LiveTab> createState() => _LiveTabState();
}

class _LiveTabState extends State<_LiveTab> {
  TrainStatus? _status;
  TrainMetrics? _metrics;
  bool _loading = true;
  String? _error;
  Timer? _poll;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _tick();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _tick(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _tick({bool quiet = false}) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final st = await api.trainStatus();
      TrainMetrics? mt;
      if (st.running || st.phase != 'idle') {
        mt = await api.trainMetrics();
      }
      if (!mounted) return;
      final wasRunning = _status?.running ?? false;
      setState(() {
        _status = st;
        if (mt != null) _metrics = mt;
        _loading = false;
        _error = null;
      });
      if (wasRunning && !st.running) {
        // Run just ended — refresh metrics one last time so charts are complete.
        final m = await api.trainMetrics();
        if (mounted) setState(() => _metrics = m);
      }
    } catch (e) {
      if (!mounted) return;
      if (!quiet || _status == null) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _stop() async {
    final st = _status;
    if (st == null) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Stop training?'),
        content: const Text('Stop and save keeps a checkpoint you can resume from. Cancel training discards it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'keep'), child: const Text('Keep going')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Stop and save')),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == null || choice == 'keep') return;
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

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _tick));

    final st = _status;
    final running = st?.running == true;
    if (st == null || (!running && st.phase == 'idle')) {
      return RefreshIndicator(
        onRefresh: _tick,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
          children: [
            EmptyState(
              icon: Icons.bolt_rounded,
              title: 'No training running',
              message: 'Training runs started here or on the Studio desktop show up live on this tab.',
            ),
            if (_metrics != null && !_metrics!.isEmpty) ...[
              const SectionHeader('Last run metrics'),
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
          ],
        ),
      );
    }

    final m = _metrics;
    final color = st.phase == 'training'
        ? StudioColors.success
        : st.phase == 'error'
            ? StudioColors.danger
            : StudioColors.info;

    return RefreshIndicator(
      onRefresh: _tick,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          StudioCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    StatusPill(label: _phaseLabel(st.phase), color: color, pulse: running),
                    const Spacer(),
                    if (running)
                      OutlinedButton.icon(
                        onPressed: _stopping ? null : _stop,
                        icon: const Icon(Icons.stop_circle_outlined, size: 17, color: StudioColors.danger),
                        label: const Text('Stop', style: TextStyle(color: StudioColors.danger)),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          side: BorderSide(color: StudioColors.danger.withValues(alpha: 0.4)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  st.modelName.isEmpty ? 'Training run' : st.modelName,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (st.message.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(st.message, style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.55))),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text('Epoch ${st.epoch.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text(
                      st.totalSteps > 0 ? '${st.step} / ${st.totalSteps} steps' : 'Preparing…',
                      style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.6)),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                StudioBar(value: st.progress, height: 9, color: color),
                const SizedBox(height: 6),
                Text(
                  '${(st.progress * 100).toStringAsFixed(1)}%',
                  style: TextStyle(fontSize: 11.5, color: context.colors.onSurface.withValues(alpha: 0.5)),
                ),
                if (st.error != null) ...[
                  const SizedBox(height: 10),
                  ErrorBox(st.error!),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _MetricChip(label: 'Loss', value: st.loss == null ? '—' : st.loss!.toStringAsFixed(4)),
                    _MetricChip(label: 'LR', value: Fmt.sci(st.learningRate)),
                    _MetricChip(label: 'Elapsed', value: st.elapsedSeconds == null ? '—' : Fmt.duration(st.elapsedSeconds!)),
                    _MetricChip(label: 'ETA', value: st.etaSeconds == null ? '—' : Fmt.duration(st.etaSeconds!)),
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
          if (st.outputDir.isNotEmpty) ...[
            const SectionHeader('Output'),
            StudioCard(
              child: KVRow('Checkpoint folder', st.outputDir),
            ),
          ],
        ],
      ),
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
      case 'loading':
      case 'configuring':
      case 'downloading':
      case 'preparing':
        return phase[0].toUpperCase() + phase.substring(1);
      default:
        return phase.isEmpty ? 'Idle' : phase[0].toUpperCase() + phase.substring(1);
    }
  }
}

class _MetricChip extends StatelessWidget {
  final String label;
  final String value;
  const _MetricChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.5))),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// History
// -----------------------------------------------------------------------------

class _HistoryTab extends StatefulWidget {
  const _HistoryTab();

  @override
  State<_HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<_HistoryTab> with AutomaticKeepAliveClientMixin {
  List<TrainRun> _runs = [];
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await api.trainRuns();
      if (!mounted) return;
      setState(() {
        _runs = r;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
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
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _load));
    if (_runs.isEmpty) {
      return const EmptyState(icon: Icons.history_rounded, title: 'No training runs yet', message: 'Runs you start will be listed here with their loss curves.');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        itemCount: _runs.length,
        itemBuilder: (ctx, i) {
          final r = _runs[i];
          final c = _statusColor(r.status);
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
                          r.projectName.isNotEmpty ? r.projectName : r.modelName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                        ),
                      ),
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
                      _MiniStat(label: 'steps', value: r.totalSteps > 0 ? '${r.finalStep}/${r.totalSteps}' : '—'),
                      _MiniStat(label: 'loss', value: r.finalLoss == null ? '—' : r.finalLoss!.toStringAsFixed(4)),
                      _MiniStat(label: 'time', value: r.durationSeconds > 0 ? Fmt.duration(r.durationSeconds) : '—'),
                    ],
                  ),
                  if (r.errorMessage.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(r.errorMessage, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: StudioColors.danger)),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showRun(TrainRun r) {
    showStudioSheet<void>(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(r.projectName.isNotEmpty ? r.projectName : 'Training run', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              StatusPill(label: r.status, color: _statusColor(r.status)),
              const SizedBox(height: 12),
              KVRow('Model', r.modelName),
              KVRow('Dataset', r.datasetName),
              KVRow('Run id', r.id),
              KVRow('Started', r.startedAt),
              KVRow('Ended', r.endedAt.isEmpty ? '—' : r.endedAt),
              KVRow('Steps', '${r.finalStep} / ${r.totalSteps}'),
              KVRow('Final loss', r.finalLoss == null ? '—' : r.finalLoss!.toStringAsFixed(4)),
              KVRow('Duration', r.durationSeconds > 0 ? Fmt.duration(r.durationSeconds) : '—'),
              if (r.errorMessage.isNotEmpty) ...[
                const SizedBox(height: 8),
                ErrorBox(r.errorMessage),
              ],
              if (r.lossSparkline.length > 2) ...[
                const SizedBox(height: 14),
                const Text('Loss', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SparkChart(values: r.lossSparkline, height: 110),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  const _MiniStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          Text(label, style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.5))),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// New run
// -----------------------------------------------------------------------------

class _NewRunTab extends StatefulWidget {
  const _NewRunTab();

  @override
  State<_NewRunTab> createState() => _NewRunTabState();
}

class _NewRunTabState extends State<_NewRunTab> with AutomaticKeepAliveClientMixin {
  final _modelController = TextEditingController();
  final _datasetController = TextEditingController();
  final _projectController = TextEditingController();
  final _lrController = TextEditingController(text: '2e-4');
  final _epochsController = TextEditingController(text: '1');
  final _seqController = TextEditingController(text: '2048');
  final _loraRController = TextEditingController(text: '16');
  final _loraAlphaController = TextEditingController(text: '16');

  String _method = 'QLoRA';
  String _format = 'auto';
  int _batch = 1;
  int _accum = 4;
  bool _starting = false;
  bool _loadedChoices = false;
  List<ModelInfo> _models = [];
  List<DatasetItem> _datasets = [];

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    for (final c in [_modelController, _datasetController, _projectController, _lrController, _epochsController, _seqController, _loraRController, _loraAlphaController]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _ensureChoices() async {
    if (_loadedChoices) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    _loadedChoices = true;
    try {
      final results = await Future.wait([api.models(), api.localDatasets()]);
      if (!mounted) return;
      setState(() {
        _models = results[0] as List<ModelInfo>;
        _datasets = results[1] as List<DatasetItem>;
      });
    } catch (_) {}
  }

  String _trainingType() {
    switch (_method) {
      case 'LoRA':
      case 'QLoRA':
        return 'LoRA/QLoRA';
      case 'Full finetune':
        return 'Full Finetuning';
      default:
        return 'Continued Pretraining';
    }
  }

  Future<void> _start() async {
    final model = _modelController.text.trim();
    final dataset = _datasetController.text.trim();
    if (model.isEmpty) {
      toast(context, 'Choose a model to train');
      return;
    }
    if (_method != 'Continued Pretraining' && dataset.isEmpty) {
      toast(context, 'Choose a dataset');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start training?'),
        content: Text('$_method on $model will start on your Studio server and use GPU / memory until it finishes.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Start training')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final payload = <String, dynamic>{
      'model_name': model,
      'training_type': _trainingType(),
      'format_type': _format,
      'project_name': _projectController.text.trim().isEmpty ? null : _projectController.text.trim(),
      'load_in_4bit': _method == 'QLoRA',
      'use_lora': _method == 'LoRA' || _method == 'QLoRA',
      'max_seq_length': int.tryParse(_seqController.text.trim()) ?? 2048,
      'num_epochs': int.tryParse(_epochsController.text.trim()) ?? 1,
      'learning_rate': _lrController.text.trim(),
      'batch_size': _batch,
      'gradient_accumulation_steps': _accum,
      'lora_r': int.tryParse(_loraRController.text.trim()) ?? 16,
      'lora_alpha': int.tryParse(_loraAlphaController.text.trim()) ?? 16,
      'lora_dropout': 0.0,
      'packing': true,
      'train_on_completions': true,
      'random_seed': 3407,
    };
    if (dataset.isNotEmpty) {
      // Local dataset refs (ref:…) go in local_datasets, otherwise treat as a HF repo.
      if (dataset.startsWith('ref:')) {
        payload['local_datasets'] = [dataset];
      } else if (_datasets.any((d) => d.id == dataset)) {
        payload['local_datasets'] = [dataset];
      } else {
        payload['hf_dataset'] = dataset;
      }
    }

    setState(() => _starting = true);
    try {
      await context.read<AppState>().api!.startTraining(payload);
      if (!mounted) return;
      toast(context, 'Training started — watch the Live tab');
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Could not start: $e');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _pickModel() async {
    await _ensureChoices();
    if (!mounted) return;
    // Training needs local weights, so only local models are offered here.
    final m = await showModelPicker(context, loadOnPick: false, localOnly: true);
    if (m?.local != null) setState(() => _modelController.text = m!.local!.id);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _ensureChoices();
    final scheme = context.colors;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        const SectionHeader('Model'),
        StudioCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _modelController,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Model name or path',
                  hintText: 'unsloth/Qwen3.5-4B or a local model',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.search_rounded, size: 20),
                    onPressed: _pickModel,
                    tooltip: 'Pick installed model',
                  ),
                ),
              ),
              if (_models.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in _models.take(6))
                      ActionChip(
                        label: Text(m.shortName, style: const TextStyle(fontSize: 11.5)),
                        onPressed: () => setState(() => _modelController.text = m.id),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SectionHeader('Method'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final method in ['QLoRA', 'LoRA', 'Full finetune', 'Continued Pretraining'])
              ChoiceChip(
                label: Text(method),
                selected: _method == method,
                onSelected: (_) => setState(() => _method = method),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          {
            'QLoRA': '4-bit base model + LoRA adapter — lowest memory.',
            'LoRA': 'Full-precision base model + LoRA adapter — medium memory.',
            'Full finetune': 'Trains every weight — highest memory.',
            'Continued Pretraining': 'Raw-text domain adaptation.',
          }[_method]!,
          style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55)),
        ),
        const SectionHeader('Dataset'),
        StudioCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              TextField(
                controller: _datasetController,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Hugging Face dataset or local dataset',
                  hintText: 'owner/dataset-name',
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _format,
                decoration: const InputDecoration(labelText: 'Dataset format'),
                items: const [
                  DropdownMenuItem(value: 'auto', child: Text('Auto detect')),
                  DropdownMenuItem(value: 'chatml', child: Text('ChatML (messages)')),
                  DropdownMenuItem(value: 'alpaca', child: Text('Alpaca (instruction / output)')),
                  DropdownMenuItem(value: 'sharegpt', child: Text('ShareGPT conversations')),
                  DropdownMenuItem(value: 'raw', child: Text('Raw text')),
                ],
                onChanged: (v) => setState(() => _format = v ?? 'auto'),
              ),
              if (_datasets.isNotEmpty) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('On this server', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.55))),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in _datasets.take(8))
                      ActionChip(
                        label: Text('${d.name}${d.rows > 0 ? ' · ${d.rows} rows' : ''}', style: const TextStyle(fontSize: 11.5)),
                        onPressed: () => setState(() => _datasetController.text = d.id),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SectionHeader('Hyperparameters'),
        StudioCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _lrController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Learning rate'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _epochsController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Epochs'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _seqController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Max seq length'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _projectController,
                      decoration: const InputDecoration(labelText: 'Project name'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _Stepper(
                      label: 'Batch size',
                      value: _batch,
                      min: 1,
                      max: 32,
                      onChanged: (v) => setState(() => _batch = v),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Stepper(
                      label: 'Grad accum',
                      value: _accum,
                      min: 1,
                      max: 64,
                      onChanged: (v) => setState(() => _accum = v),
                    ),
                  ),
                ],
              ),
              if (_method == 'QLoRA' || _method == 'LoRA') ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _loraRController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'LoRA rank (r)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _loraAlphaController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'LoRA alpha'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _starting ? null : _start,
            icon: _starting
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.play_arrow_rounded, size: 19),
            label: Text(_starting ? 'Starting…' : 'Start training'),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Defaults follow Unsloth’s recommended settings. Advanced options (optimizer, save steps, LoRA targets, offload, multi-GPU) stay on the desktop Studio.',
          style: TextStyle(fontSize: 11.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.5)),
        ),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  const _Stepper({required this.label, required this.value, required this.min, required this.max, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.6))),
        const SizedBox(height: 4),
        Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: context.isDark ? const Color(0xFF222222) : const Color(0xFFF4F4F2),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: value > min ? () => onChanged(value - 1) : null,
                icon: const Icon(Icons.remove_rounded, size: 17),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
              Expanded(child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: value < max ? () => onChanged(value + 1) : null,
                icon: const Icon(Icons.add_rounded, size: 17),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Export
// -----------------------------------------------------------------------------

class _ExportTab extends StatefulWidget {
  const _ExportTab();

  @override
  State<_ExportTab> createState() => _ExportTabState();
}

class _ExportTabState extends State<_ExportTab> with AutomaticKeepAliveClientMixin {
  ExportStatus? _status;
  bool _loading = true;
  String? _error;
  Timer? _poll;
  String? _lastOp;
  final _checkpointController = TextEditingController();
  final _dirController = TextEditingController();
  final _quantController = TextEditingController(text: 'q4_k_m');
  String _kind = 'gguf';
  bool _busy = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load(initial: true);
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _checkpointController.dispose();
    _dirController.dispose();
    _quantController.dispose();
    super.dispose();
  }

  Future<void> _load({bool initial = false}) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final s = await api.exportStatus();
      if (!mounted) return;
      setState(() {
        _status = s;
        _loading = false;
        _error = null;
      });
      if (s.lastOpId != null && s.lastOpId != _lastOp && !s.active) {
        _lastOp = s.lastOpId;
        if (_lastOp != null) {
          toast(context, 'Export ${s.lastOpStatus ?? 'finished'}${s.lastOpOutputPath != null ? ': ${s.lastOpOutputPath}' : ''}');
        }
      }
    } catch (e) {
      if (!mounted) return;
      if (initial) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _start() async {
    final cp = _checkpointController.text.trim();
    if (cp.isEmpty) {
      toast(context, 'Enter a checkpoint path first');
      return;
    }
    if (_dirController.text.trim().isEmpty) {
      toast(context, 'Enter an output folder');
      return;
    }
    final payload = <String, dynamic>{
      'op_id': 'm${DateTime.now().millisecondsSinceEpoch}',
      'load': {'checkpoint_path': cp},
    };
    if (_kind == 'gguf') {
      payload['gguf'] = {
        'save_directory': _dirController.text.trim(),
        'quantization_method': _quantController.text.trim().isEmpty ? 'q4_k_m' : _quantController.text.trim(),
      };
    } else if (_kind == 'merged') {
      payload['merged'] = [
        {
          'save_directory': _dirController.text.trim(),
          'format_type': 'merged-16bit',
        }
      ];
    } else {
      payload['lora'] = {
        'save_directory': _dirController.text.trim(),
      };
    }
    setState(() => _busy = true);
    try {
      await context.read<AppState>().api!.post('/api/export/run', payload);
      if (mounted) toast(context, 'Export started');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: () => _load(initial: true)));
    final s = _status;
    final scheme = context.colors;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        StudioCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('Export status', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const Spacer(),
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
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SectionHeader('New export'),
        StudioCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              TextField(
                controller: _checkpointController,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Checkpoint path',
                  hintText: '/path/to/checkpoint-30',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _kind,
                decoration: const InputDecoration(labelText: 'Format'),
                items: const [
                  DropdownMenuItem(value: 'gguf', child: Text('GGUF (llama.cpp · LM Studio · Ollama)')),
                  DropdownMenuItem(value: 'merged', child: Text('Merged safetensors (16-bit)')),
                  DropdownMenuItem(value: 'lora', child: Text('LoRA adapter only')),
                ],
                onChanged: (v) => setState(() => _kind = v ?? 'gguf'),
              ),
              const SizedBox(height: 10),
              if (_kind == 'gguf')
                TextField(
                  controller: _quantController,
                  decoration: const InputDecoration(labelText: 'Quantization', hintText: 'q4_k_m'),
                ),
              if (_kind == 'gguf') const SizedBox(height: 10),
              TextField(
                controller: _dirController,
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
          'Exports run on your Studio server. Pushing to Hugging Face stays on the desktop app.',
          style: TextStyle(fontSize: 11.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.5)),
        ),
      ],
    );
  }
}
