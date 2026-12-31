import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class ImagesPage extends StatefulWidget {
  const ImagesPage({super.key});

  @override
  State<ImagesPage> createState() => _ImagesPageState();
}

class _ImagesPageState extends State<ImagesPage> {
  final _prompt = TextEditingController();
  final _negative = TextEditingController();
  final _seed = TextEditingController();

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _status = {};
  List<Map<String, dynamic>> _gallery = [];
  Map<String, dynamic>? _latest;

  bool _generating = false;
  bool _cancelRequested = false;
  int _genId = 0;
  double? _progressValue;
  String _progressText = 'Generating…';

  bool _showNegative = false;
  bool _showMore = false;
  int _width = 512;
  int _height = 512;
  double _steps = 20;
  double _guidance = 4.0;

  static const _presets = <(String, int, int)>[
    ('512×512', 512, 512),
    ('768×768', 768, 768),
    ('1024×1024', 1024, 1024),
    ('1024×768', 1024, 768),
    ('768×1024', 768, 1024),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _prompt.dispose();
    _negative.dispose();
    _seed.dispose();
    super.dispose();
  }

  bool get _loaded => _status['loaded'] == true;

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final results = await Future.wait([api.imagesStatus(), api.imageGallery()]);
      if (!mounted) return;
      setState(() {
        _status = results[0] as Map<String, dynamic>;
        _gallery = (results[1] as List).cast<Map<String, dynamic>>();
        _loading = false;
        _error = null;
      });
    } on StudioApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  double? _fractionFrom(Map<String, dynamic> p) {
    final raw = p['progress'] ?? p['percent'];
    if (raw is num) {
      final v = raw.toDouble();
      return (v > 1 ? v / 100 : v).clamp(0.0, 1.0);
    }
    final step = p['step'];
    final total = p['total_steps'];
    if (step is num && total is num && total > 0) {
      return (step / total).clamp(0.0, 1.0);
    }
    return null;
  }

  List<Map<String, dynamic>> _imagesFrom(Map<String, dynamic> p) {
    final raw = p['images'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  Future<void> _generate() async {
    final api = context.read<AppState>().api;
    if (api == null || _generating) return;
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) return;

    final id = ++_genId;
    setState(() {
      _generating = true;
      _cancelRequested = false;
      _progressValue = null;
      _progressText = 'Generating…';
      _error = null;
    });

    final body = <String, dynamic>{
      'prompt': prompt,
      if (_negative.text.trim().isNotEmpty) 'negative_prompt': _negative.text.trim(),
      'width': _width,
      'height': _height,
      'steps': _steps.round(),
      'guidance': _guidance,
      'seed': int.tryParse(_seed.text.trim()) ?? -1,
    };

    Map<String, dynamic>? firstImages;
    try {
      final resp = await api.imageGenerate(body);
      if (!mounted || id != _genId) return;
      final direct = _imagesFrom(resp);
      if (direct.isNotEmpty) {
        firstImages = direct.first;
      } else {
        // Poll for completion, up to 180 s.
        var polls = 0;
        final deadline = DateTime.now().add(const Duration(seconds: 180));
        while (DateTime.now().isBefore(deadline)) {
          if (_cancelRequested || id != _genId) break;
          await Future.delayed(const Duration(seconds: 2));
          if (!mounted || id != _genId || _cancelRequested) break;
          Map<String, dynamic> p;
          try {
            p = await api.imageProgress();
          } catch (_) {
            continue;
          }
          polls++;
          final err = p['error']?.toString();
          final statusStr = (p['status'] ?? p['state'] ?? '').toString().toLowerCase();
          final frac = _fractionFrom(p);
          final step = p['step'];
          final total = p['total_steps'];
          if (mounted && id == _genId) {
            setState(() {
              _progressValue = frac;
              _progressText = (step is num && total is num)
                  ? 'Generating… step $step/$total'
                  : 'Generating…';
            });
          }
          if (err != null && err.isNotEmpty) {
            if (mounted && id == _genId) {
              setState(() {
                _generating = false;
                _error = err;
              });
              toast(context, err);
            }
            return;
          }
          if (const {'done', 'complete', 'completed', 'idle', 'failed', 'error'}.contains(statusStr)) {
            break;
          }
          final active = p['active'] ?? p['running'];
          if (polls >= 1 && active == false) break;
          final imgs = _imagesFrom(p);
          if (imgs.isNotEmpty) {
            firstImages = imgs.first;
            break;
          }
        }
      }
    } on StudioApiException catch (e) {
      if (!mounted || id != _genId) return;
      setState(() {
        _generating = false;
        _error = e.message;
      });
      toast(context, e.message);
      return;
    } catch (e) {
      if (!mounted || id != _genId) return;
      setState(() {
        _generating = false;
        _error = e.toString();
      });
      return;
    }

    if (!mounted || id != _genId) return;
    setState(() => _generating = false);
    await _load();
    if (!mounted || id != _genId) return;
    if (firstImages != null) {
      setState(() => _latest = firstImages);
    } else if (_gallery.isNotEmpty) {
      setState(() => _latest = _gallery.first);
    }
  }

  Future<void> _cancel() async {
    final api = context.read<AppState>().api;
    _cancelRequested = true;
    try {
      await api?.cancelImageGenerate();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _generating = false);
  }

  Future<void> _openPreview(Map<String, dynamic> item) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    final url = (item['url'] ?? '').toString();
    if (url.isEmpty) return;
    await showStudioSheet(
      context: context,
      scroll: true,
      isScrollControlled: true,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.network(
              api.mediaUrl(url),
              headers: api.mediaHeaders,
              fit: BoxFit.cover,
              width: double.infinity,
              loadingBuilder: (c, child, progress) => progress == null
                  ? child
                  : const SizedBox(height: 200, child: Center(child: CircularProgressIndicator())),
              errorBuilder: (c, e, s) => const SizedBox(
                height: 200,
                child: Center(child: Icon(Icons.broken_image_outlined, size: 40)),
              ),
            ),
          ),
          const SizedBox(height: 14),
          KVRow('Prompt', (item['prompt'] ?? '').toString()),
          if ((item['negative_prompt'] ?? '').toString().isNotEmpty)
            KVRow('Negative', (item['negative_prompt'] ?? '').toString()),
          KVRow('Size', '${item['width'] ?? '?'}×${item['height'] ?? '?'}'),
          KVRow('Steps', '${item['steps'] ?? '—'}'),
          KVRow('Guidance', '${item['guidance'] ?? '—'}'),
          KVRow('Seed', '${item['seed'] ?? '—'}'),
          KVRow('Created', (item['created_at'] ?? '').toString()),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy prompt'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: (item['prompt'] ?? '').toString()));
                    toast(context, 'Prompt copied');
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Delete'),
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: ctx,
                      builder: (dctx) => AlertDialog(
                        title: const Text('Delete image?'),
                        content: const Text('This removes it from the gallery on the server.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(dctx, true), child: const Text('Delete')),
                        ],
                      ),
                    );
                    if (confirmed != true) return;
                    try {
                      await api.deleteImage((item['id'] ?? '').toString());
                      if (!mounted) return;
                      await _load();
                      if (ctx.mounted) Navigator.pop(ctx);
                    } on StudioApiException catch (e) {
                      if (mounted) toast(context, e.message);
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final api = app.api;
    if (api == null) {
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: const [
          EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'Not connected',
            message: 'Connect to a server first',
          ),
        ],
      );
    }

    final families = (_status['supported_families'] is List)
        ? (_status['supported_families'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final repo = (_status['display_repo_id'] ?? _status['repo_id'] ?? '').toString();
    final family = (_status['family'] ?? '').toString();

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        SectionHeader(
          'Image model',
          action: IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: _load,
          ),
        ),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusPill(
                    label: _loaded ? 'Loaded' : 'Not loaded',
                    color: _loaded ? StudioColors.success : StudioColors.warning,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _loaded
                          ? (repo.isNotEmpty ? repo : (family.isNotEmpty ? family : 'Image model loaded'))
                          : 'Load an image model in Unsloth Studio on your Mac (Images tab), then tap refresh.',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, height: 1.35),
                    ),
                  ),
                ],
              ),
              if (families.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: families.take(6).map((f) => Chip(label: Text(f, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
                ),
              ],
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ErrorBox(_error!, onRetry: _load),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _prompt,
          minLines: 2,
          maxLines: 5,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Describe the image…',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          icon: Icon(_showNegative ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
          label: const Text('Negative prompt'),
          onPressed: () => setState(() => _showNegative = !_showNegative),
        ),
        if (_showNegative)
          TextField(
            controller: _negative,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: 'What to avoid…',
              border: OutlineInputBorder(),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _presets.map((p) {
            final selected = _width == p.$2 && _height == p.$3;
            return ChoiceChip(
              label: Text(p.$1),
              selected: selected,
              onSelected: (_) => setState(() {
                _width = p.$2;
                _height = p.$3;
              }),
            );
          }).toList(),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          icon: Icon(_showMore ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
          label: const Text('More settings'),
          onPressed: () => setState(() => _showMore = !_showMore),
        ),
        if (_showMore) ...[
          Row(
            children: [
              const Text('Steps', style: TextStyle(fontSize: 13)),
              const SizedBox(width: 8),
              Expanded(
                child: Slider(
                  value: _steps,
                  min: 1,
                  max: 50,
                  divisions: 49,
                  label: '${_steps.round()}',
                  onChanged: (v) => setState(() => _steps = v),
                ),
              ),
              SizedBox(width: 36, child: Text('${_steps.round()}', textAlign: TextAlign.end)),
            ],
          ),
          Row(
            children: [
              const Text('Guidance', style: TextStyle(fontSize: 13)),
              const SizedBox(width: 8),
              Expanded(
                child: Slider(
                  value: _guidance,
                  min: 0,
                  max: 10,
                  divisions: 20,
                  label: _guidance.toStringAsFixed(1),
                  onChanged: (v) => setState(() => _guidance = v),
                ),
              ),
              SizedBox(width: 36, child: Text(_guidance.toStringAsFixed(1), textAlign: TextAlign.end)),
            ],
          ),
          TextField(
            controller: _seed,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              hintText: 'Seed (blank = random)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          icon: const Icon(Icons.auto_awesome_rounded),
          label: const Text('Generate'),
          onPressed: (_generating || !_loaded || _prompt.text.trim().isEmpty) ? null : _generate,
        ),
        if (_generating) ...[
          const SizedBox(height: 12),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: _progressValue),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(_progressText, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    TextButton(onPressed: _cancel, child: const Text('Cancel')),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_latest != null && (_latest!['url'] ?? '').toString().isNotEmpty) ...[
          const SizedBox(height: 16),
          SectionHeader('Latest result'),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: () {
                final w = _latest!['width'];
                final h = _latest!['height'];
                if (w is num && h is num && w > 0 && h > 0) return w / h;
                return 1.0;
              }(),
              child: Image.network(
                api.mediaUrl(_latest!['url'] as String),
                headers: api.mediaHeaders,
                fit: BoxFit.cover,
                loadingBuilder: (c, child, progress) => progress == null
                    ? child
                    : const Center(child: CircularProgressIndicator()),
                errorBuilder: (c, e, s) => const Center(child: Icon(Icons.broken_image_outlined, size: 40)),
              ),
            ),
          ),
        ],
        SectionHeader('Gallery', trailing: '(${_gallery.length})'),
        if (_loading)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else if (_gallery.isEmpty)
          const EmptyState(
            icon: Icons.photo_library_outlined,
            title: 'No images yet',
            message: 'Generate an image above — it will appear here.',
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _gallery.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.85,
            ),
            itemBuilder: (context, i) {
              final item = _gallery[i];
              final url = (item['url'] ?? '').toString();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () => _openPreview(item),
                        child: url.isEmpty
                            ? const Center(child: Icon(Icons.broken_image_outlined))
                            : Image.network(
                                api.mediaUrl(url),
                                headers: api.mediaHeaders,
                                fit: BoxFit.cover,
                                width: double.infinity,
                                loadingBuilder: (c, child, progress) => progress == null
                                    ? child
                                    : const Center(child: CircularProgressIndicator()),
                                errorBuilder: (c, e, s) => const Center(child: Icon(Icons.broken_image_outlined)),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    (item['prompt'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}
