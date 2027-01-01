import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_ext_train.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'train_shared.dart';

/// Image / video LoRA (diffusion) training — backed by `/api/train/diffusion/*`.
class TrainDiffusionTab extends StatefulWidget {
  const TrainDiffusionTab({super.key});

  @override
  State<TrainDiffusionTab> createState() => _TrainDiffusionTabState();
}

class _TrainDiffusionTabState extends State<TrainDiffusionTab> with AutomaticKeepAliveClientMixin {
  final _baseModel = TextEditingController();
  final _dataDir = TextEditingController();
  final _outputDir = TextEditingController();
  final _instancePrompt = TextEditingController();
  final _steps = TextEditingController(text: '500');
  final _lr = TextEditingController(text: '0.0001');
  final _rank = TextEditingController(text: '16');
  final _batch = TextEditingController(text: '1');

  int _resolution = 1024;
  String _scheduler = 'constant';
  String _precision = 'bf16';

  List<Map<String, dynamic>> _families = [];
  List<String> _datasetNames = [];
  List<Map<String, dynamic>> _examples = [];
  List<Map<String, dynamic>> _runs = [];
  List<String> _datasetImages = [];

  String _selectedFamily = '';
  Map<String, dynamic>? _status;
  bool _loading = true;
  String? _error;
  bool _starting = false;
  bool _stopping = false;
  bool _uploading = false;
  bool _importing = false;
  bool _loadingImages = false;
  Timer? _poll;
  bool _tickBusy = false;
  bool _wasActive = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _init();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _tick(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in [_baseModel, _dataDir, _outputDir, _instancePrompt, _steps, _lr, _rank, _batch]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _init() async {
    await Future.wait([
      _loadInfo(),
      _tick(),
    ]);
    _loadExamples();
  }

  Future<void> _loadInfo() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final info = await api.diffusionInfo();
      if (!mounted) return;
      setState(() {
        _families = info['families'] is List
            ? [for (final f in info['families'] as List) if (f is Map) Map<String, dynamic>.from(f)]
            : [];
        _datasetNames = info['dataset_names'] is List
            ? [for (final n in info['dataset_names'] as List) n.toString()]
            : [];
      });
      if (_selectedFamily.isEmpty) {
        // Prefer SDXL as a sensible default (works on lighter machines; other
        // families carry host-specific VRAM/CUDA notes).
        final preferred = _families.where((f) => f['name'] == 'sdxl').toList();
        final fam = preferred.isNotEmpty ? preferred.first : (_families.isNotEmpty ? _families.first : null);
        if (fam != null) _applyFamily(fam);
      }
      if (_dataDir.text.trim().isEmpty && _datasetNames.isNotEmpty) {
        final nonReserved = _datasetNames.where((n) => !['recipes', 'seed-uploads', 'unstructured-uploads'].contains(n)).toList();
        _dataDir.text = nonReserved.isNotEmpty ? nonReserved.first : _datasetNames.first;
        _loadDatasetImages();
      }
    } catch (e) {
      if (mounted && _status == null) {
        setState(() {
          _loading = false;
          _error = e is StudioApiException ? e.message : e.toString();
        });
      }
    }
  }

  void _applyFamily(Map<String, dynamic> fam) {
    final name = (fam['name'] ?? '').toString();
    _selectedFamily = name;
    _baseModel.text = (fam['default_base'] ?? '').toString();
    final defs = fam['defaults'];
    if (defs is Map) {
      if (defs['learning_rate'] != null) _lr.text = defs['learning_rate'].toString();
      if (defs['lora_rank'] != null) _rank.text = defs['lora_rank'].toString();
      if (defs['resolution'] is num) {
        final r = (defs['resolution'] as num).toInt();
        _resolution = {512, 768, 1024}.contains(r) ? r : (r < 640 ? 512 : (r < 896 ? 768 : 1024));
      }
      if (defs['train_steps'] != null) _steps.text = defs['train_steps'].toString();
      if (defs['lr_scheduler'] != null) {
        final s = defs['lr_scheduler'].toString();
        if ({'constant', 'linear', 'cosine', 'constant_with_warmup'}.contains(s)) _scheduler = s;
      }
    }
    if (_outputDir.text.trim().isEmpty || _outputDir.text.startsWith('lora_')) {
      final stamp = DateTime.now().millisecondsSinceEpoch % 100000;
      _outputDir.text = 'lora_${name}_$stamp';
    }
  }

  Map<String, dynamic>? get _currentFamily {
    for (final f in _families) {
      if (f['name'] == _selectedFamily) return f;
    }
    return null;
  }

  Future<void> _loadExamples() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final ex = await api.diffusionDatasetExamples();
      if (mounted) setState(() => _examples = ex);
    } catch (_) {}
  }

  Future<void> _tick({bool quiet = false}) async {
    if (_tickBusy) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    _tickBusy = true;
    try {
      final st = await api.diffusionStatus();
      if (!mounted) return;
      final active = st['active'] == true;
      setState(() {
        _status = st;
        _loading = false;
        _error = null;
      });
      if (active || _wasActive || st['job_id'] != null) {
        if (!quiet || (active != _wasActive)) {
          try {
            final r = await api.diffusionRuns();
            if (mounted) setState(() => _runs = r);
          } catch (_) {}
        }
      }
      _wasActive = active;
    } catch (e) {
      if (!mounted) return;
      if (!quiet) {
        setState(() {
          _loading = false;
          _error = e is StudioApiException ? e.message : e.toString();
        });
      }
    } finally {
      _tickBusy = false;
    }
  }

  Future<void> _loadDatasetImages() async {
    final name = _dataDir.text.trim();
    final api = context.read<AppState>().api;
    if (api == null || name.isEmpty) return;
    setState(() => _loadingImages = true);
    try {
      final imgs = await api.diffusionDatasetImageNames(name);
      if (mounted) setState(() => _datasetImages = imgs);
    } catch (_) {
      if (mounted) setState(() => _datasetImages = []);
    } finally {
      if (mounted) setState(() => _loadingImages = false);
    }
  }

  Future<void> _uploadImages() async {
    final api = context.read<AppState>().api;
    final name = _dataDir.text.trim();
    if (api == null || name.isEmpty) {
      toast(context, 'Enter a dataset folder name first');
      return;
    }
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked.isEmpty || !mounted) return;
    final files = <({String name, List<int> bytes})>[];
    for (final f in picked) {
      files.add((name: f.name, bytes: await f.readAsBytes()));
    }
    if (!mounted) return;
    setState(() => _uploading = true);
    try {
      await api.diffusionUploadImages(name, files);
      if (mounted) {
        toast(context, 'Uploaded ${files.length} image(s) to "$name"');
        if (!_datasetNames.contains(name)) _datasetNames = [..._datasetNames, name];
        await _loadDatasetImages();
      }
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _importExampleSheet() async {
    final api = context.read<AppState>().api;
    if (api == null || _importing) return;
    final ex = await showStudioSheet<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Import example dataset', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text('Downloaded to your Studio server from Hugging Face.',
                  style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.6))),
              const SizedBox(height: 10),
              for (final e in _examples)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0,
                  color: context.colors.onSurface.withValues(alpha: 0.04),
                  child: ListTile(
                    title: Text((e['label'] ?? e['id'] ?? '').toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    subtitle: Text('${e['description'] ?? ''}\nTrigger: ${e['suggested_trigger'] ?? '—'}',
                        style: const TextStyle(fontSize: 11.5)),
                    isThreeLine: true,
                    trailing: const Icon(Icons.download_rounded, size: 20),
                    onTap: () => Navigator.pop(ctx, e),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (ex == null || !mounted) return;
    setState(() => _importing = true);
    toast(context, 'Downloading example dataset to Studio server…');
    try {
      final res = await api.diffusionImportExample(ex['id'].toString());
      final name = (res['name'] ?? res['dataset_name'] ?? ex['id']).toString();
      if (mounted) {
        toast(context, 'Example dataset imported');
        if (!_datasetNames.contains(name)) _datasetNames = [..._datasetNames, name];
        setState(() {
          _dataDir.text = name;
          final trig = ex['suggested_trigger']?.toString();
          if (trig != null && trig.isNotEmpty && _instancePrompt.text.isEmpty) {
            _instancePrompt.text = trig;
          }
        });
        await _loadDatasetImages();
      }
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Import failed: $e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _start() async {
    final base = _baseModel.text.trim();
    final dataDir = _dataDir.text.trim();
    final outDir = _outputDir.text.trim();
    if (base.isEmpty || dataDir.isEmpty || outDir.isEmpty) {
      toast(context, 'Base model, dataset folder and output name are all required');
      return;
    }
    final body = <String, dynamic>{
      'base_model': base,
      'data_dir': dataDir,
      'output_dir': outDir,
      'model_family': _selectedFamily.isEmpty ? null : _selectedFamily,
      'instance_prompt': _instancePrompt.text.trim().isEmpty ? null : _instancePrompt.text.trim(),
      'resolution': _resolution,
      'train_steps': int.tryParse(_steps.text.trim()) ?? 500,
      'learning_rate': double.tryParse(_lr.text.trim()) ?? 0.0001,
      'train_batch_size': int.tryParse(_batch.text.trim()) ?? 1,
      'lora_rank': int.tryParse(_rank.text.trim()) ?? 16,
      'lora_alpha': int.tryParse(_rank.text.trim()) ?? 16,
      'lr_scheduler': _scheduler,
      'mixed_precision': _precision,
    };
    final fam = _currentFamily;
    final note = (fam?['vram_note'] ?? '').toString();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start Image LoRA training?'),
        content: Text(
          'Family: ${_currentFamily?['label'] ?? _selectedFamily}\nDataset: $dataDir\nSteps: ${body['train_steps']} at $_resolution px\n\n'
          '${note.isNotEmpty ? 'Host note: $note\n\n' : ''}'
          'Runs on your Studio server and cannot run at the same time as LLM training.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Start')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _starting = true);
    try {
      await context.read<AppState>().api!.diffusionStart(body);
      if (mounted) toast(context, 'Image LoRA training started');
      await _tick();
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Could not start: $e');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _stop() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Stop Image LoRA training?'),
        content: const Text('Sends a stop request to the diffusion trainer on your Studio server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep going')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Stop')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _stopping = true);
    try {
      await context.read<AppState>().api!.diffusionStop();
      if (mounted) toast(context, 'Stop requested');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Stop failed: $e');
    } finally {
      if (mounted) {
        setState(() => _stopping = false);
        _tick();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final st = _status;
    final active = st?['active'] == true;
    final fam = _currentFamily;

    if (_loading && st == null) return const Center(child: CircularProgressIndicator());

    final statusLabel = active
        ? 'Training'
        : ((st?['status'] ?? 'idle').toString());
    final step = (st?['step'] as num?)?.toInt() ?? 0;
    final total = (st?['total_steps'] as num?)?.toInt() ?? 0;
    final inLoad = st?['in_model_load'] == true;
    final loadStageLabel = (st?['model_load_stage'] ?? '').toString();
    final loadProgRaw = st?['model_load_progress'];
    final loadProg = loadProgRaw is num
        ? (loadProgRaw > 1 ? loadProgRaw.toDouble() / 100 : loadProgRaw.toDouble()).clamp(0.0, 1.0)
        : null;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_loadInfo(), _tick()]);
        await _loadDatasetImages();
      },
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (_error != null) ...[
            ErrorBox(_error!, onRetry: _init),
            const SizedBox(height: 10),
          ],
          StudioCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    StatusPill(
                      label: statusLabel,
                      color: active ? StudioColors.success : (statusLabel == 'error' ? StudioColors.danger : StudioColors.info),
                      pulse: active,
                    ),
                    const Spacer(),
                    if (active)
                      OutlinedButton.icon(
                        onPressed: _stopping ? null : _stop,
                        icon: const Icon(Icons.stop_circle_outlined, size: 17, color: StudioColors.danger),
                        label: Text(_stopping ? 'Stopping…' : 'Stop', style: const TextStyle(color: StudioColors.danger)),
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 10)),
                      ),
                  ],
                ),
                if (st != null && (st['message'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(st['message'].toString(), style: const TextStyle(fontSize: 12.5)),
                ],
                if (inLoad) ...[
                  const SizedBox(height: 10),
                  Text('Loading model${loadStageLabel.isEmpty ? '' : ': $loadStageLabel'}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 5),
                  StudioBar(value: loadProg ?? 0, height: 7, color: StudioColors.info),
                ] else if (total > 0) ...[
                  const SizedBox(height: 12),
                  StudioBar(value: (step / total).clamp(0.0, 1.0), height: 8),
                  const SizedBox(height: 4),
                  Text('$step / $total steps (${(step / total * 100).toStringAsFixed(1)}%)',
                      style: TextStyle(fontSize: 11.5, color: context.colors.onSurface.withValues(alpha: 0.55))),
                ],
                if (active || st?['loss'] != null) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      TrainMetricChip(label: 'Loss', value: st?['loss'] != null ? (st!['loss'] as num).toStringAsFixed(4) : '—'),
                      TrainMetricChip(
                        label: 'Avg loss',
                        value: st?['avg_loss'] != null ? (st!['avg_loss'] as num).toStringAsFixed(4) : '—',
                      ),
                      TrainMetricChip(
                        label: 'LR',
                        value: st?['learning_rate'] != null ? Fmt.sci(st!['learning_rate'] as num?) : '—',
                      ),
                      if (st?['num_images'] != null) TrainMetricChip(label: 'Images', value: '${st!['num_images']}'),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SectionHeader('Image dataset'),
          StudioCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _dataDir,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Dataset folder name',
                    hintText: 'e.g. my-dog-dataset',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in _datasetNames)
                      ChoiceChip(
                        label: Text(d, style: const TextStyle(fontSize: 11.5)),
                        selected: _dataDir.text.trim() == d,
                        onSelected: (_) {
                          setState(() => _dataDir.text = d);
                          _loadDatasetImages();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _uploading ? null : _uploadImages,
                      icon: _uploading
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.add_photo_alternate_outlined, size: 17),
                      label: Text(_uploading ? 'Uploading…' : 'Upload images'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _importing || _examples.isEmpty ? null : _importExampleSheet,
                      icon: _importing
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.download_rounded, size: 17),
                      label: Text(_importing ? 'Importing…' : 'Example dataset'),
                    ),
                    TextButton.icon(
                      onPressed: _loadingImages ? null : _loadDatasetImages,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: Text(_datasetImages.isEmpty ? 'Show images' : '${_datasetImages.length} images'),
                    ),
                  ],
                ),
                if (_datasetImages.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  LayoutBuilder(builder: (ctx, c) {
                    final tile = ((c.maxWidth - 20) / 4).clamp(48.0, 110.0);
                    return Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final fn in _datasetImages.take(12))
                          SizedBox(
                            width: tile,
                            height: tile,
                            child: Builder(builder: (ctx2) {
                              final api = context.read<AppState>().api;
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(
                                  api?.diffusionImageUrl(_dataDir.text.trim(), fn) ?? '',
                                  headers: api != null ? {'Authorization': 'Bearer ${api.token}'} : null,
                                  fit: BoxFit.cover,
                                  cacheWidth: 200,
                                  errorBuilder: (context, error, stackTrace) => Container(
                                    color: context.colors.onSurface.withValues(alpha: 0.06),
                                    child: const Icon(Icons.broken_image_outlined, size: 20),
                                  ),
                                ),
                              );
                            }),
                          ),
                      ],
                    );
                  }),
                ],
                const SizedBox(height: 6),
                Text('Captions come from matching .txt files next to images, or the instance prompt below.',
                    style: TextStyle(fontSize: 11.5, color: context.colors.onSurface.withValues(alpha: 0.55))),
              ],
            ),
          ),
          const SectionHeader('Model & settings'),
          StudioCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _selectedFamily.isEmpty ? null : _selectedFamily,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Model family'),
                  items: [
                    for (final f in _families)
                      DropdownMenuItem(value: (f['name'] ?? '').toString(), child: Text((f['label'] ?? f['name']).toString(), overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (name) {
                    if (name == null) return;
                    final f = _families.where((x) => x['name'] == name).toList();
                    if (f.isNotEmpty) setState(() => _applyFamily(f.first));
                  },
                ),
                if (fam != null && (fam['vram_note'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: StudioColors.warning.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(fam['vram_note'].toString(),
                        style: TextStyle(fontSize: 11.5, height: 1.35, color: context.colors.onSurface.withValues(alpha: 0.85))),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _baseModel,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Base model (Hugging Face id)'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _instancePrompt,
                  decoration: const InputDecoration(
                    labelText: 'Instance / trigger prompt (optional)',
                    hintText: 'a photo of sks dog',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _outputDir,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Run / output folder name'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _steps,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Train steps'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _lr,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Learning rate'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        isExpanded: true,
                        initialValue: _resolution,
                        decoration: const InputDecoration(labelText: 'Resolution'),
                        items: const [
                          DropdownMenuItem(value: 512, child: Text('512')),
                          DropdownMenuItem(value: 768, child: Text('768')),
                          DropdownMenuItem(value: 1024, child: Text('1024')),
                        ],
                        onChanged: (v) => setState(() => _resolution = v ?? 1024),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _rank,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'LoRA rank'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _precision,
                        decoration: const InputDecoration(labelText: 'Precision'),
                        items: const [
                          DropdownMenuItem(value: 'bf16', child: Text('bf16')),
                          DropdownMenuItem(value: 'fp16', child: Text('fp16')),
                          DropdownMenuItem(value: 'no', child: Text('fp32')),
                        ],
                        onChanged: (v) => setState(() => _precision = v ?? 'bf16'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _batch,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Batch size'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        initialValue: _scheduler,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'LR scheduler'),
                        items: const [
                          DropdownMenuItem(value: 'constant', child: Text('constant')),
                          DropdownMenuItem(value: 'linear', child: Text('linear')),
                          DropdownMenuItem(value: 'cosine', child: Text('cosine')),
                          DropdownMenuItem(value: 'constant_with_warmup', child: Text('constant + warmup')),
                        ],
                        onChanged: (v) => setState(() => _scheduler = v ?? 'constant'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (_starting || active) ? null : _start,
              icon: _starting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_arrow_rounded, size: 19),
              label: Text(active ? 'Image LoRA training in progress…' : (_starting ? 'Starting…' : 'Start Image LoRA training')),
            ),
          ),
          if (_runs.isNotEmpty) ...[
            const SectionHeader('Image LoRA runs'),
            for (final r in _runs.take(12))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: StudioCard(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (r['output_dir'] ?? r['job_id'] ?? r['base_model'] ?? 'Run').toString().split('/').last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'step ${r['step'] ?? r['global_step'] ?? '—'}${r['loss'] != null ? ' · loss ${(r['loss'] as num).toStringAsFixed(4)}' : ''}',
                              style: TextStyle(fontSize: 11.5, color: context.colors.onSurface.withValues(alpha: 0.55)),
                            ),
                          ],
                        ),
                      ),
                      StatusPill(label: (r['status'] ?? '—').toString(), color: StudioColors.info),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
