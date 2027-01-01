import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_ext_train.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/model_picker.dart';
import 'train_shared.dart';

class TrainNewRunTab extends StatefulWidget {
  final ValueNotifier<Map<String, dynamic>?>? seedListenable;
  final VoidCallback? onStarted;

  const TrainNewRunTab({super.key, this.seedListenable, this.onStarted});

  @override
  State<TrainNewRunTab> createState() => _TrainNewRunTabState();
}

class _TrainNewRunTabState extends State<TrainNewRunTab> with AutomaticKeepAliveClientMixin {
  final _modelController = TextEditingController();
  final _datasetController = TextEditingController();
  final _projectController = TextEditingController();
  final _lrController = TextEditingController(text: '2e-4');
  final _epochsController = TextEditingController(text: '1');
  final _seqController = TextEditingController(text: '2048');
  final _loraRController = TextEditingController(text: '16');
  final _loraAlphaController = TextEditingController(text: '16');
  final _maxStepsController = TextEditingController();
  final _warmupController = TextEditingController(text: '0');
  final _weightDecayController = TextEditingController(text: '0.001');
  final _saveStepsController = TextEditingController(text: '100');
  final _seedController = TextEditingController(text: '3407');
  final _dropoutController = TextEditingController(text: '0.0');
  final _targetModulesController = TextEditingController();

  String _method = 'QLoRA';
  String _format = 'auto';
  String _optim = 'adamw_8bit';
  String _scheduler = 'linear';
  int _batch = 1;
  int _accum = 4;
  bool _starting = false;
  bool _packing = true;
  bool _trainOnCompletions = true;
  bool _rslora = false;
  bool _dora = false;
  bool _loadedChoices = false;
  bool _uploadingDataset = false;
  bool _previewing = false;
  List<ModelInfo> _models = [];
  List<DatasetItem> _datasets = [];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.seedListenable?.addListener(_onSeed);
  }

  @override
  void didUpdateWidget(covariant TrainNewRunTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seedListenable != widget.seedListenable) {
      oldWidget.seedListenable?.removeListener(_onSeed);
      widget.seedListenable?.addListener(_onSeed);
    }
  }

  @override
  void dispose() {
    widget.seedListenable?.removeListener(_onSeed);
    for (final c in [
      _modelController,
      _datasetController,
      _projectController,
      _lrController,
      _epochsController,
      _seqController,
      _loraRController,
      _loraAlphaController,
      _maxStepsController,
      _warmupController,
      _weightDecayController,
      _saveStepsController,
      _seedController,
      _dropoutController,
      _targetModulesController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onSeed() {
    final seed = widget.seedListenable?.value;
    if (seed == null) return;
    applyConfigDraft(seed);
    widget.seedListenable?.value = null;
  }

  /// Applies a saved run config into the form (also called directly by tests).
  void applyConfigDraft(Map<String, dynamic> c) {
    setState(() {
      final type = (c['training_type'] ?? '').toString();
      final rl = (c['rl_method'] ?? '').toString();
      final rlLabel = trainRlMethods.entries.where((e) => e.value == rl).map((e) => e.key).firstOrNull;
      if (rlLabel != null) {
        _method = rlLabel;
      } else if (type == 'Full Finetuning') {
        _method = 'Full finetune';
      } else if (type == 'Continued Pretraining') {
        _method = 'Continued Pretraining';
      } else {
        _method = (c['load_in_4bit'] == false) ? 'LoRA' : 'QLoRA';
      }
      _modelController.text = (c['model_name'] ?? '').toString();
      final ld = c['local_datasets'];
      if (ld is List && ld.isNotEmpty) {
        _datasetController.text = ld.first.toString();
      } else {
        _datasetController.text = (c['hf_dataset'] ?? '').toString();
      }
      _format = (c['format_type'] ?? 'auto').toString();
      const validFormats = {'auto', 'chatml', 'alpaca', 'sharegpt', 'conversational', 'raw'};
      if (!validFormats.contains(_format)) _format = 'auto';
      _projectController.text = (c['project_name'] ?? '').toString();
      _lrController.text = trainNumText(c['learning_rate'], '2e-4');
      _epochsController.text = trainNumText(c['num_epochs'], '1');
      _maxStepsController.text = c['max_steps'] == null ? '' : trainNumText(c['max_steps'], '');
      _seqController.text = trainNumText(c['max_seq_length'], '2048');
      _batch = int.tryParse(trainNumText(c['batch_size'], '1')) ?? 1;
      _accum = int.tryParse(trainNumText(c['gradient_accumulation_steps'], '4')) ?? 4;
      _loraRController.text = trainNumText(c['lora_r'], '16');
      _loraAlphaController.text = trainNumText(c['lora_alpha'], '16');
      _optim = (c['optim'] ?? 'adamw_8bit').toString();
      if (!['adamw_8bit', 'adamw_torch', 'adafactor'].contains(_optim)) _optim = 'adamw_8bit';
      _scheduler = (c['lr_scheduler_type'] ?? 'linear').toString();
      if (!['linear', 'cosine', 'constant', 'constant_with_warmup'].contains(_scheduler)) _scheduler = 'linear';
      _packing = c['packing'] != false;
      _trainOnCompletions = c['train_on_completions'] == true;
      _warmupController.text = trainNumText(c['warmup_steps'], '0');
      _weightDecayController.text = trainNumText(c['weight_decay'], '0.001');
      _saveStepsController.text = trainNumText(c['save_steps'], '100');
      _seedController.text = trainNumText(c['random_seed'], '3407');
      _dropoutController.text = trainNumText(c['lora_dropout'], '0.0');
      _rslora = c['use_rslora'] == true;
      _dora = c['use_dora'] == true;
      final tm = c['target_modules'];
      _targetModulesController.text = tm is List ? tm.join(', ') : (tm?.toString() ?? '');
    });
  }

  void _selectMethod(String method) {
    setState(() {
      _method = method;
      if (method == 'Continued Pretraining') {
        _format = 'raw';
        _trainOnCompletions = false;
        _packing = true;
      } else if (isRlMethod(method)) {
        _trainOnCompletions = false;
        _packing = false;
      } else {
        if (_format == 'raw') _format = 'auto';
        _trainOnCompletions = true;
      }
    });
  }

  String get _methodDescription {
    switch (_method) {
      case 'QLoRA':
        return '4-bit base model + LoRA adapter — lowest memory.';
      case 'LoRA':
        return '16-bit base model + LoRA adapter — medium memory.';
      case 'Full finetune':
        return 'Trains every weight — highest memory.';
      case 'Continued Pretraining':
        return 'Raw-text domain adaptation (labels are the text itself).';
      case 'GRPO':
        return 'Reinforcement learning with verifiable rewards on a LoRA adapter (needs prompt dataset).';
      case 'DPO':
      case 'ORPO':
      case 'KTO':
        return 'Preference optimization on a LoRA adapter (dataset needs chosen/rejected or preference columns).';
      default:
        return '';
    }
  }

  Future<void> _ensureChoices({bool force = false}) async {
    if (_loadedChoices && !force) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final results = await Future.wait([
        api.models(),
        api.hubLocalDatasets(),
      ]);
      if (!mounted) return;
      setState(() {
        _models = (results[0] as List<ModelInfo>).where((m) => !m.id.startsWith('external::')).toList();
        _datasets = results[1] as List<DatasetItem>;
        _loadedChoices = true;
      });
    } catch (_) {
      if (mounted && _loadedChoices == false) {
        setState(() => _loadedChoices = false);
      }
    }
  }

  Future<void> _uploadDataset() async {
    final api = context.read<AppState>().api;
    if (api == null || _uploadingDataset) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jsonl', 'json', 'csv', 'txt'],
    );
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    setState(() => _uploadingDataset = true);
    try {
      await api.uploadHubDataset(f.name, bytes);
      final items = await api.hubLocalDatasets();
      if (!mounted) return;
      setState(() {
        _datasets = items;
        _loadedChoices = true;
        final match = items.where((d) => d.name == f.name || d.id.contains(f.name) || d.localPath.endsWith(f.name)).toList();
        final chosen = match.isNotEmpty ? match.first : (items.isNotEmpty ? items.first : null);
        if (chosen != null && chosen.datasetRef.isNotEmpty) {
          _datasetController.text = chosen.datasetRef;
        } else {
          _datasetController.text = f.name;
        }
      });
      toast(context, 'Uploaded ${f.name} — selected for training');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _uploadingDataset = false);
    }
  }

  Future<void> _browseLocalDatasets() async {
    await _ensureChoices();
    if (!mounted) return;
    final api = context.read<AppState>().api;
    final chosen = await showStudioSheet<DatasetItem>(
      context: context,
      builder: (ctx) {
        var items = _datasets;
        var query = '';
        return StatefulBuilder(builder: (sctx, setLocal) {
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? items
              : items.where((d) => d.name.toLowerCase().contains(q) || d.localPath.toLowerCase().contains(q)).toList();
          return Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(child: Text('Server datasets', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      onPressed: () async {
                        final fresh = await api?.hubLocalDatasets();
                        if (fresh != null) {
                          setLocal(() => items = fresh);
                          if (mounted) setState(() => _datasets = fresh);
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (items.isNotEmpty) ...[
                  TextField(
                    autofocus: false,
                    onChanged: (v) => setLocal(() => query = v),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Filter ${items.length} datasets…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      suffixIcon: query.isEmpty ? null : IconButton(icon: const Icon(Icons.close_rounded, size: 18), onPressed: () => setLocal(() => query = '')),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (filtered.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: EmptyState(
                      icon: Icons.folder_open_rounded,
                      title: 'No local datasets found',
                      message: 'Upload a .jsonl, .json or .csv file, or enter a Hugging Face dataset id.',
                    ),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final d = filtered[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.description_outlined, size: 20),
                          title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            d.datasetRef,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          onTap: () => Navigator.pop(ctx, d),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        });
      },
    );
    if (chosen != null && mounted) {
      setState(() => _datasetController.text = chosen.datasetRef.isNotEmpty ? chosen.datasetRef : chosen.id);
    }
  }

  Future<void> _previewTokens() async {
    final api = context.read<AppState>().api;
    final model = _modelController.text.trim();
    if (api == null) return;
    if (model.isEmpty) {
      toast(context, 'Choose a model first (its tokenizer is used for preview)');
      return;
    }
    var dataset = _datasetController.text.trim();
    var sampleText = '';
    if (dataset.isEmpty) {
      final ctrl = TextEditingController();
      final entered = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Preview custom text'),
          content: TextField(
            controller: ctrl,
            maxLines: 4,
            decoration: const InputDecoration(hintText: 'Paste sample text to tokenize…'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Preview')),
          ],
        ),
      );
      if (!mounted || entered == null || entered.trim().isEmpty) return;
      sampleText = entered;
      dataset = '';
    }
    setState(() => _previewing = true);
    try {
      final sel = resolveDatasetSelection(dataset, _datasets);
      final body = <String, dynamic>{
        'model_name': model,
        'format_type': _method == 'Continued Pretraining' ? 'raw' : _format,
        'train_on_completions': _trainOnCompletions,
        'is_cpt': _method == 'Continued Pretraining',
        'max_seq_length': int.tryParse(_seqController.text.trim()) ?? 2048,
        'num_samples': 2,
        if (sampleText.isNotEmpty)
          'text': sampleText
        else if (sel.isLocal)
          'dataset_name': sel.value
        else
          'dataset_name': sel.value,
      };
      final res = await api.trainTokenPreview(body);
      if (!mounted) return;
      final samples = tokenPreviewSamples(res);
      await showStudioSheet<void>(
        context: context,
        builder: (ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Token preview', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: StudioColors.success.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(width: 5),
                    const Text('trained (loss computed)', style: TextStyle(fontSize: 11.5)),
                    const SizedBox(width: 14),
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: context.colors.onSurface.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(width: 5),
                    const Text('masked out', style: TextStyle(fontSize: 11.5)),
                  ],
                ),
                const SizedBox(height: 12),
                if (samples.isEmpty)
                  SelectableText(
                    (res['formatted_text'] ?? res['text'] ?? res['sample'] ?? res['samples'] ?? res).toString(),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  )
                else
                  for (var s = 0; s < samples.length; s++) ...[
                    Text(
                      'Sample ${s + 1} · ${samples[s]['num_tokens'] ?? '—'} tokens · ${samples[s]['num_trained'] ?? '—'} trained',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 3,
                      runSpacing: 3,
                      children: [
                        for (final t in (samples[s]['tokens'] as List? ?? const []))
                          if (t is List && t.length >= 2)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                              decoration: BoxDecoration(
                                color: (t.length > 2 && t[2] == true)
                                    ? StudioColors.success.withValues(alpha: 0.20)
                                    : context.colors.onSurface.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                t[1].toString().replaceAll('\n', '↵'),
                                style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                              ),
                            ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Preview failed: $e');
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _start() async {
    final model = _modelController.text.trim();
    final dataset = _datasetController.text.trim();
    if (model.isEmpty) {
      toast(context, 'Choose a model to train');
      return;
    }
    if (dataset.isEmpty) {
      toast(context, 'Choose a dataset (local file or Hugging Face id)');
      return;
    }
    final payload = buildTrainStartPayload(
      modelName: model,
      method: _method,
      datasetInput: dataset,
      localDatasets: _datasets,
      formatType: _format,
      projectName: _projectController.text,
      learningRate: _lrController.text,
      numEpochs: int.tryParse(_epochsController.text.trim()) ?? 1,
      maxSeqLength: int.tryParse(_seqController.text.trim()) ?? 2048,
      batchSize: _batch,
      gradAccum: _accum,
      loraR: int.tryParse(_loraRController.text.trim()) ?? 16,
      loraAlpha: int.tryParse(_loraAlphaController.text.trim()) ?? 16,
      loraDropout: double.tryParse(_dropoutController.text.trim()) ?? 0.0,
      trainOnCompletions: _trainOnCompletions,
      packing: _packing,
      maxSteps: int.tryParse(_maxStepsController.text.trim()),
      saveSteps: int.tryParse(_saveStepsController.text.trim()) ?? 100,
      warmupSteps: int.tryParse(_warmupController.text.trim()) ?? 0,
      weightDecay: double.tryParse(_weightDecayController.text.trim()),
      optim: _optim,
      lrSchedulerType: _scheduler,
      randomSeed: int.tryParse(_seedController.text.trim()) ?? 3407,
      useRslora: _rslora,
      useDora: _dora,
      targetModulesCsv: _targetModulesController.text,
    );

    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Start $_method training?'),
        content: Text('Model: $model\nDataset: ${resolveDatasetSelection(dataset, _datasets).value}\n\nRuns on your Studio server and uses GPU / memory until it finishes.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Start training')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _starting = true);
    try {
      await context.read<AppState>().api!.startTrainingChecked(payload);
      if (!mounted) return;
      toast(context, 'Training request accepted — opening Live');
      widget.onStarted?.call();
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
    final m = await showModelPicker(context, loadOnPick: false, localOnly: true);
    if (m?.local != null && mounted) setState(() => _modelController.text = m!.local!.id);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_loadedChoices) _ensureChoices();
    final scheme = context.colors;
    final showLora = _method != 'Full finetune';

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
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
                    for (final m in _models.take(10))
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
            for (final method in trainMethodChoices)
              ChoiceChip(
                label: Text(method),
                selected: _method == method,
                onSelected: (_) => _selectMethod(method),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(_methodDescription, style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55))),
        const SectionHeader('Dataset'),
        StudioCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _datasetController,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Hugging Face dataset, local path or ref',
                  hintText: 'owner/dataset-name or pick below',
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: _uploadingDataset ? null : _uploadDataset,
                    icon: _uploadingDataset
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.upload_file_rounded, size: 17),
                    label: Text(_uploadingDataset ? 'Uploading…' : 'Upload file'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _browseLocalDatasets,
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: Text('Server datasets (${_datasets.length})'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _format,
                decoration: const InputDecoration(labelText: 'Dataset format'),
                items: const [
                  DropdownMenuItem(value: 'auto', child: Text('Auto detect')),
                  DropdownMenuItem(value: 'chatml', child: Text('ChatML (messages)')),
                  DropdownMenuItem(value: 'conversational', child: Text('Conversational (chat template)', overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'alpaca', child: Text('Alpaca (instruction / output)', overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'sharegpt', child: Text('ShareGPT conversations', overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'raw', child: Text('Raw text (pretraining)', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() {
                  _format = v ?? 'auto';
                  if (_format == 'raw') _trainOnCompletions = false;
                }),
              ),
              if (_datasets.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('On this server', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.55))),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in _datasets.take(10))
                      ActionChip(
                        label: Text(d.name, style: const TextStyle(fontSize: 11.5), overflow: TextOverflow.ellipsis),
                        onPressed: () => setState(() => _datasetController.text = d.datasetRef.isNotEmpty ? d.datasetRef : d.id),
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
                    child: TrainStepper(
                      label: 'Batch size',
                      value: _batch,
                      min: 1,
                      max: 32,
                      onChanged: (v) => setState(() => _batch = v),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TrainStepper(
                      label: 'Grad accum',
                      value: _accum,
                      min: 1,
                      max: 64,
                      onChanged: (v) => setState(() => _accum = v),
                    ),
                  ),
                ],
              ),
              if (showLora) ...[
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
        const SizedBox(height: 12),
        StudioCard(
          padding: EdgeInsets.zero,
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            title: const Text('Advanced options', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: Text('Optimizer, scheduler, steps, masking, packing and LoRA options',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5))),
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _optim,
                      decoration: const InputDecoration(labelText: 'Optimizer'),
                      items: const [
                        DropdownMenuItem(value: 'adamw_8bit', child: Text('adamw_8bit')),
                        DropdownMenuItem(value: 'adamw_torch', child: Text('adamw_torch')),
                        DropdownMenuItem(value: 'adafactor', child: Text('adafactor')),
                      ],
                      onChanged: (v) => setState(() => _optim = v ?? 'adamw_8bit'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _scheduler,
                      decoration: const InputDecoration(labelText: 'LR scheduler'),
                      items: const [
                        DropdownMenuItem(value: 'linear', child: Text('linear')),
                        DropdownMenuItem(value: 'cosine', child: Text('cosine')),
                        DropdownMenuItem(value: 'constant', child: Text('constant')),
                        DropdownMenuItem(value: 'constant_with_warmup', child: Text('constant + warmup')),
                      ],
                      onChanged: (v) => setState(() => _scheduler = v ?? 'linear'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _maxStepsController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Max steps (opt.)', hintText: 'auto'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _warmupController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Warmup steps'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _weightDecayController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Weight decay'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _saveStepsController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Save steps'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _seedController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Random seed'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _dropoutController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'LoRA dropout'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _targetModulesController,
                decoration: const InputDecoration(
                  labelText: 'LoRA target modules (comma separated, optional)',
                  hintText: 'q_proj, k_proj, v_proj, o_proj',
                ),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Train on completions only', style: TextStyle(fontSize: 13)),
                subtitle: const Text('Mask prompt tokens so loss applies to the assistant answer', style: TextStyle(fontSize: 11)),
                value: _trainOnCompletions,
                onChanged: (v) => setState(() => _trainOnCompletions = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Sequence packing', style: TextStyle(fontSize: 13)),
                value: _packing,
                onChanged: (v) => setState(() => _packing = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('RS-LoRA', style: TextStyle(fontSize: 13)),
                value: _rslora,
                onChanged: (v) => setState(() => _rslora = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('DoRA', style: TextStyle(fontSize: 13)),
                value: _dora,
                onChanged: (v) => setState(() => _dora = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: _previewing ? null : _previewTokens,
              icon: _previewing
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.token_rounded, size: 18),
              label: Text(_previewing ? 'Tokenizing…' : 'Preview tokens'),
            ),
          ],
        ),
        const SizedBox(height: 10),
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
          'Training runs on your Studio server and shares GPU memory with chat and image inference. Stop other inference jobs first if Studio asks for exclusive memory.',
          style: TextStyle(fontSize: 11.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.5)),
        ),
      ],
    );
  }
}
