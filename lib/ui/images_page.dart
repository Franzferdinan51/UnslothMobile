import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class _ImgTab {
  final String id;
  final String label;
  final String hint;
  final IconData icon;
  const _ImgTab(this.id, this.label, this.hint, this.icon);
}

/// Mirrors Studio's Images tools: Generate, Transform, Edit, Inpaint, Extend,
/// Upscale, Reference, plus the training pointer the Audio page carries.
const _imgTabs = [
  _ImgTab('generate', 'Generate', 'Make a new image from a prompt.', Icons.auto_awesome_rounded),
  _ImgTab('transform', 'Transform', 'Redraw a source image — strength says how far to move from it.', Icons.tune_rounded),
  _ImgTab('edit', 'Edit', 'Change the picture by describing the change.', Icons.edit_rounded),
  _ImgTab('inpaint', 'Inpaint', 'Paint the region to regenerate, then describe it.', Icons.brush_rounded),
  _ImgTab('extend', 'Extend', 'Grow the canvas outward and fill the new area in.', Icons.open_in_full_rounded),
  _ImgTab('upscale', 'Upscale', 'Make the picture bigger with more detail.', Icons.hd_rounded),
  _ImgTab('reference', 'Reference', 'Use pictures as references for a NEW image (no strength).', Icons.collections_bookmark_rounded),
  _ImgTab('train', 'Train', 'Train an image LoRA on the host.', Icons.science_outlined),
];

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

  String _tab = 'generate';

  // Condition inputs shared by the image-conditioned tabs.
  Map<String, dynamic>? _source;
  final List<Map<String, dynamic>> _refs = [];
  double _strength = 0.65;
  double _upscaleFactor = 2.0;
  double _extendPct = 25.0;
  final Set<String> _extendSides = {'right'};
  final List<List<Offset>> _strokes = [];
  double _brush = 0.09;

  bool _generating = false;
  bool _preparing = false;
  String _prepText = 'Preparing…';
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

  double get _sourceAspect {
    final s = _source;
    if (s == null) return 1;
    final w = s['width'];
    final h = s['height'];
    if (w is num && h is num && w > 0 && h > 0) return w / h;
    return 1;
  }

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

  // ---- Building condition inputs -------------------------------------------

  String _mimeFor(String url) {
    final low = url.toLowerCase();
    if (low.contains('.jpg') || low.contains('.jpeg')) return 'image/jpeg';
    if (low.contains('.webp')) return 'image/webp';
    return 'image/png';
  }

  Future<String> _dataUrlFor(StudioApi api, Map<String, dynamic> item) async {
    final url = (item['url'] ?? '').toString();
    if (url.isEmpty) throw StudioApiException('That image has no file on the server.');
    final bytes = await api.fetchBytes(url);
    return 'data:${_mimeFor(url)};base64,${base64Encode(bytes)}';
  }

  Future<String> _sourceDataUrl(StudioApi api) => _dataUrlFor(api, _source!);

  /// Renders the painted strokes to a white-on-black mask PNG (white =
  /// repaint, the format the server documents for `mask_image`).
  Future<String> _maskDataUrl() async {
    final aspect = _sourceAspect;
    const maxDim = 768;
    final w = aspect >= 1 ? maxDim : (maxDim * aspect).round();
    final h = aspect >= 1 ? (maxDim / aspect).round() : maxDim;
    final rec = ui.PictureRecorder();
    final cvs = Canvas(rec, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
    cvs.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF000000));
    final strokeWidth = (_brush * w).clamp(2.0, 400.0).toDouble();
    final p = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.fill;
    for (final stroke in _strokes) {
      if (stroke.length == 1) {
        cvs.drawCircle(Offset(stroke.first.dx * w, stroke.first.dy * h), strokeWidth / 2, dot);
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx * w, stroke.first.dy * h);
      for (final pt in stroke.skip(1)) {
        path.lineTo(pt.dx * w, pt.dy * h);
      }
      cvs.drawPath(path, p);
    }
    final img = await rec.endRecording().toImage(w, h);
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    return 'data:image/png;base64,${base64Encode(bd!.buffer.asUint8List())}';
  }

  /// Grows the source canvas on the chosen sides; the new area is transparent
  /// for the outpaint workflow to fill in.
  Future<String> _extendedDataUrl(StudioApi api) async {
    final url = (_source!['url'] ?? '').toString();
    final bytes = await api.fetchBytes(url);
    final codec = await ui.instantiateImageCodec(bytes);
    final im = (await codec.getNextFrame()).image;
    final pct = _extendPct / 100;
    final dl = _extendSides.contains('left') ? (im.width * pct).round() : 0;
    final dr = _extendSides.contains('right') ? (im.width * pct).round() : 0;
    final dt = _extendSides.contains('top') ? (im.height * pct).round() : 0;
    final db = _extendSides.contains('bottom') ? (im.height * pct).round() : 0;
    final nw = im.width + dl + dr;
    final nh = im.height + dt + db;
    final rec = ui.PictureRecorder();
    final cvs = Canvas(rec, Rect.fromLTWH(0, 0, nw.toDouble(), nh.toDouble()));
    cvs.drawImage(im, Offset(dl.toDouble(), dt.toDouble()), Paint()..filterQuality = FilterQuality.high);
    final out = await rec.endRecording().toImage(nw, nh);
    final bd = await out.toByteData(format: ui.ImageByteFormat.png);
    return 'data:image/png;base64,${base64Encode(bd!.buffer.asUint8List())}';
  }

  // ---- Submit & poll -------------------------------------------------------

  Future<void> _generate() async {
    final api = context.read<AppState>().api;
    if (api == null || _generating || _preparing) return;
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) {
      toast(context, 'Describe what you want first');
      return;
    }
    final tab = _tab;
    if (tab == 'train') return;
    if (tab != 'generate' && tab != 'reference' && _source == null) {
      toast(context, 'Pick a source image first');
      return;
    }
    if (tab == 'reference' && _refs.isEmpty) {
      toast(context, 'Pick at least one reference image');
      return;
    }
    if (tab == 'inpaint' && _strokes.isEmpty) {
      toast(context, 'Paint the area to regenerate first');
      return;
    }
    if (tab == 'extend' && _extendSides.isEmpty) {
      toast(context, 'Pick at least one side to extend');
      return;
    }

    setState(() {
      _preparing = true;
      _prepText = 'Preparing…';
      _error = null;
    });

    final body = <String, dynamic>{
      'prompt': prompt,
      if (_negative.text.trim().isNotEmpty) 'negative_prompt': _negative.text.trim(),
      'steps': _steps.round(),
      'guidance': _guidance,
      'seed': int.tryParse(_seed.text.trim()) ?? -1,
    };
    try {
      switch (tab) {
        case 'transform':
          body['init_image'] = await _sourceDataUrl(api);
          body['strength'] = _strength;
        case 'edit':
          body['init_image'] = await _sourceDataUrl(api);
          body['workflow'] = 'edit';
          body['strength'] = _strength;
        case 'inpaint':
          if (mounted) setState(() => _prepText = 'Building the mask…');
          body['init_image'] = await _sourceDataUrl(api);
          body['mask_image'] = await _maskDataUrl();
          body['strength'] = _strength;
        case 'extend':
          if (mounted) setState(() => _prepText = 'Building the extended canvas…');
          body['source_image'] = await _sourceDataUrl(api);
          body['init_image'] = await _extendedDataUrl(api);
          body['workflow'] = 'outpaint';
        case 'upscale':
          body['init_image'] = await _sourceDataUrl(api);
          body['upscale'] = _upscaleFactor;
          body['strength'] = _strength;
        case 'reference':
          if (mounted) setState(() => _prepText = 'Loading reference images…');
          final urls = <String>[];
          for (final r in _refs) {
            urls.add(await _dataUrlFor(api, r));
          }
          body['init_image'] = urls.first;
          if (urls.length > 1) body['reference_images'] = urls.sublist(1);
          body['workflow'] = 'reference';
          body['width'] = _width;
          body['height'] = _height;
        default: // generate
          body['width'] = _width;
          body['height'] = _height;
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _preparing = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
      return;
    }
    if (!mounted) return;
    await _submit(api, body);
  }

  Future<void> _submit(StudioApi api, Map<String, dynamic> body) async {
    final id = ++_genId;
    setState(() {
      _preparing = false;
      _generating = true;
      _cancelRequested = false;
      _progressValue = null;
      _progressText = 'Generating…';
      _error = null;
    });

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

  // ---- Pickers -------------------------------------------------------------

  Future<void> _pickFromGallery(void Function(Map<String, dynamic>) onPick) async {
    if (_gallery.isEmpty) await _load();
    if (!mounted) return;
    if (_gallery.isEmpty) {
      toast(context, 'No images in the gallery yet — generate one first');
      return;
    }
    final api = context.read<AppState>().api;
    if (api == null) return;
    await showStudioSheet(
      context: context,
      scroll: true,
      isScrollControlled: true,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Pick an image', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _gallery.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 130,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.9,
            ),
            itemBuilder: (c, i) {
              final item = _gallery[i];
              final url = (item['url'] ?? '').toString();
              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  Navigator.pop(ctx);
                  onPick(item);
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: url.isEmpty
                      ? const Center(child: Icon(Icons.broken_image_outlined))
                      : Image.network(
                          api.mediaUrl(url),
                          headers: api.mediaHeaders,
                          fit: BoxFit.cover,
                          errorBuilder: (c, e, s) => const Center(child: Icon(Icons.broken_image_outlined)),
                        ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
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

  // ---- Tab body ------------------------------------------------------------

  List<Widget> _tabBody(StudioApi api) {
    final tab = _imgTabs.firstWhere((t) => t.id == _tab, orElse: () => _imgTabs.first);
    if (_tab == 'train') return [_trainInfo()];
    final needsSource = _tab == 'transform' || _tab == 'edit' || _tab == 'inpaint' || _tab == 'extend' || _tab == 'upscale';
    final isGenerate = _tab == 'generate';

    return [
      const SizedBox(height: 10),
      Text(tab.hint, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.onSurface.withValues(alpha: 0.65))),
      const SizedBox(height: 12),
      if (needsSource) ...[_sourceCard(api), const SizedBox(height: 10)],
      if (_tab == 'reference') ...[_refsCard(api), const SizedBox(height: 10)],
      if (_tab == 'inpaint' && _source != null) ...[_maskEditor(api), const SizedBox(height: 10)],
      if (_tab == 'extend') ...[_extendControls(), const SizedBox(height: 10)],
      TextField(
        controller: _prompt,
        minLines: 2,
        maxLines: 5,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: switch (_tab) {
            'transform' => 'Describe how the picture should change…',
            'edit' => 'What should change? e.g. make the sky a sunset',
            'inpaint' => 'Describe what belongs in the painted area…',
            'extend' => 'Describe what should fill the new area…',
            'upscale' => 'Optional: describe the detail to add…',
            'reference' => 'Describe the new image these references inspire…',
            _ => 'Describe the image…',
          },
          border: const OutlineInputBorder(),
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
      if (_tab == 'transform' || _tab == 'edit' || _tab == 'inpaint' || _tab == 'upscale') _strengthSlider(),
      if (isGenerate || _tab == 'reference') ..._sizePresets(),
      _moreSettings(),
      const SizedBox(height: 8),
      FilledButton.icon(
        icon: Icon(switch (_tab) {
          'inpaint' => Icons.brush_rounded,
          'extend' => Icons.open_in_full_rounded,
          'upscale' => Icons.hd_rounded,
          'edit' => Icons.edit_rounded,
          'transform' => Icons.tune_rounded,
          'reference' => Icons.collections_bookmark_rounded,
          _ => Icons.auto_awesome_rounded,
        }),
        label: Text(switch (_tab) {
          'transform' => 'Transform',
          'edit' => 'Apply edit',
          'inpaint' => 'Inpaint',
          'extend' => 'Extend',
          'upscale' => 'Upscale',
          'reference' => 'Generate from references',
          _ => 'Generate',
        }),
        onPressed: (_generating || _preparing || !_loaded || _prompt.text.trim().isEmpty) ? null : _generate,
      ),
      if (_preparing) ...[
        const SizedBox(height: 12),
        StudioCard(
          child: Row(children: [
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4)),
            const SizedBox(width: 12),
            Expanded(child: Text(_prepText)),
          ]),
        ),
      ],
    ];
  }

  Widget _trainInfo() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: const [
        SizedBox(height: 14),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Image training', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              SizedBox(height: 6),
              Text(
                'Studio trains image LoRAs from the Train tab: pick the image training recipe and your dataset there. '
                'This Images page covers inference — Generate, Transform, Edit, Inpaint, Extend, Upscale and Reference.',
                style: TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sourceCard(StudioApi api) {
    final url = (_source?['url'] ?? '').toString();
    final label = switch (_tab) {
      'inpaint' => 'Image to inpaint',
      'extend' => 'Image to extend',
      'upscale' => 'Image to upscale',
      'edit' => 'Image to edit',
      _ => 'Source image',
    };
    return StudioCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 64,
              height: 64,
              child: url.isEmpty
                  ? Icon(Icons.add_photo_alternate_outlined, color: context.colors.onSurface.withValues(alpha: 0.45))
                  : Image.network(
                      api.mediaUrl(url),
                      headers: api.mediaHeaders,
                      fit: BoxFit.cover,
                      errorBuilder: (c, e, s) => const Icon(Icons.broken_image_outlined),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                const SizedBox(height: 2),
                Text(
                  url.isEmpty ? 'Pick a picture from the gallery' : 'Tap to change',
                  style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.6)),
                ),
              ],
            ),
          ),
          if (url.isNotEmpty)
            IconButton(
              tooltip: 'Remove source',
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: () => setState(() {
                _source = null;
                _strokes.clear();
              }),
            ),
          FilledButton.tonal(
            onPressed: () => _pickFromGallery((item) => setState(() {
              _source = item;
              _strokes.clear();
            })),
            child: Text(url.isEmpty ? 'Choose' : 'Change'),
          ),
        ],
      ),
    );
  }

  Widget _refsCard(StudioApi api) {
    return StudioCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Reference images', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
              ),
              FilledButton.tonal(
                onPressed: _refs.length >= 4
                    ? null
                    : () => _pickFromGallery((item) {
                          if (!_refs.any((r) => r['id'] == item['id'])) {
                            setState(() => _refs.add(item));
                          }
                        }),
                child: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_refs.isEmpty)
            Text(
              'Add up to 4 pictures the model should draw on (subject, style, composition).',
              style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.6)),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in _refs)
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.network(
                          api.mediaUrl((r['url'] ?? '').toString()),
                          headers: api.mediaHeaders,
                          width: 64,
                          height: 64,
                          fit: BoxFit.cover,
                          errorBuilder: (c, e, s) => const SizedBox(width: 64, height: 64, child: Icon(Icons.broken_image_outlined)),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        child: GestureDetector(
                          onTap: () => setState(() => _refs.remove(r)),
                          child: const CircleAvatar(radius: 10, child: Icon(Icons.close_rounded, size: 13)),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _maskEditor(StudioApi api) {
    final url = (_source!['url'] ?? '').toString();
    return StudioCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Paint the area to regenerate', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
              ),
              TextButton(
                onPressed: _strokes.isEmpty ? null : () => setState(_strokes.clear),
                child: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          AspectRatio(
            aspectRatio: _sourceAspect,
            child: LayoutBuilder(
              builder: (ctx, c) => GestureDetector(
                onPanStart: (d) => setState(() {
                  _strokes.add([
                    Offset((d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0), (d.localPosition.dy / c.maxHeight).clamp(0.0, 1.0)),
                  ]);
                }),
                onPanUpdate: (d) => setState(() {
                  if (_strokes.isEmpty) return;
                  _strokes.last.add(Offset(
                    (d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0),
                    (d.localPosition.dy / c.maxHeight).clamp(0.0, 1.0),
                  ));
                }),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        api.mediaUrl(url),
                        headers: api.mediaHeaders,
                        fit: BoxFit.fill,
                        errorBuilder: (c, e, s) => const Center(child: Icon(Icons.broken_image_outlined)),
                      ),
                      CustomPaint(painter: _MaskPainter(strokes: _strokes, brush: _brush)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              const Text('Brush', style: TextStyle(fontSize: 12.5)),
              const SizedBox(width: 8),
              Expanded(
                child: Slider(
                  value: _brush,
                  min: 0.02,
                  max: 0.3,
                  label: '${(_brush * 100).round()}% of width',
                  onChanged: (v) => setState(() => _brush = v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _extendControls() {
    const sides = [('left', 'Left'), ('right', 'Right'), ('top', 'Top'), ('bottom', 'Bottom')];
    return StudioCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Which edges to extend', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in sides)
                FilterChip(
                  label: Text(s.$2),
                  selected: _extendSides.contains(s.$1),
                  onSelected: (on) => setState(() {
                    on ? _extendSides.add(s.$1) : _extendSides.remove(s.$1);
                  }),
                ),
            ],
          ),
          Row(
            children: [
              const Text('Amount', style: TextStyle(fontSize: 12.5)),
              const SizedBox(width: 8),
              Expanded(
                child: Slider(
                  value: _extendPct,
                  min: 10,
                  max: 100,
                  divisions: 18,
                  label: '${_extendPct.round()}%',
                  onChanged: (v) => setState(() => _extendPct = v),
                ),
              ),
              SizedBox(width: 40, child: Text('${_extendPct.round()}%', textAlign: TextAlign.end)),
            ],
          ),
          Row(
            children: [
              const Text('Upscale', style: TextStyle(fontSize: 12.5)),
              const SizedBox(width: 10),
              for (final f in const [2.0, 3.0, 4.0])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('${f.round()}×'),
                    selected: _upscaleFactor == f,
                    onSelected: (_) => setState(() => _upscaleFactor = f),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _strengthSlider() {
    return Row(
      children: [
        const Text('Strength', style: TextStyle(fontSize: 13)),
        const SizedBox(width: 8),
        Expanded(
          child: Slider(
            value: _strength,
            min: 0.05,
            max: 1.0,
            divisions: 19,
            label: _strength.toStringAsFixed(2),
            onChanged: (v) => setState(() => _strength = v),
          ),
        ),
        SizedBox(width: 36, child: Text(_strength.toStringAsFixed(2), textAlign: TextAlign.end)),
      ],
    );
  }

  List<Widget> _sizePresets() {
    return [
      const SizedBox(height: 6),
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
    ];
  }

  Widget _moreSettings() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
      ],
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
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final t in _imgTabs)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(t.icon, size: 16),
                    label: Text(t.label),
                    selected: _tab == t.id,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _tab = t.id),
                  ),
                ),
            ],
          ),
        ),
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
        ..._tabBody(api),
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

/// Paints the inpaint brush strokes over the source preview.
class _MaskPainter extends CustomPainter {
  _MaskPainter({required this.strokes, required this.brush});
  final List<List<Offset>> strokes;
  final double brush;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0x99FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (brush * size.width).clamp(3.0, size.width * 0.35).toDouble()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint()..color = const Color(0x99FFFFFF);
    for (final stroke in strokes) {
      if (stroke.length == 1) {
        canvas.drawCircle(Offset(stroke.first.dx * size.width, stroke.first.dy * size.height), p.strokeWidth / 2, dot);
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx * size.width, stroke.first.dy * size.height);
      for (final pt in stroke.skip(1)) {
        path.lineTo(pt.dx * size.width, pt.dy * size.height);
      }
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _MaskPainter old) => true;
}
