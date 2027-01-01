import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../services/create_prompt_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'media_save.dart';
import 'create_actions.dart';
import 'create_prompt_sheets.dart';
import 'create_widgets.dart';

class _VidTab {
  final String id;
  final String label;
  final String hint;
  final IconData icon;
  const _VidTab(this.id, this.label, this.hint, this.icon);
}

/// Mirrors Studio's Video tools: Create, Animate (picture → video), Reference,
/// Continue a clip, Restyle (Cosmos3 Sim-Transfer), plus the training pointer.
const _vidTabs = [
  _VidTab('create', 'Create', 'Make a video from a prompt.', Icons.movie_creation_outlined),
  _VidTab('animate', 'Animate', 'Turn a picture into a video — a first frame, optionally a last one.', Icons.image_rounded),
  _VidTab('reference', 'Reference', 'Use pictures as references for a new clip.', Icons.collections_bookmark_rounded),
  _VidTab('continue', 'Continue', 'Make the next part of an existing clip.', Icons.forward_rounded),
  _VidTab('restyle', 'Restyle', 'Redraw a clip in another style with Cosmos3 Sim-Transfer.', Icons.palette_outlined),
  _VidTab('train', 'Train', 'Train a video LoRA on the host.', Icons.science_outlined),
];

class VideoPage extends StatefulWidget {
  const VideoPage({super.key});

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  final _prompt = TextEditingController();
  final _negative = TextEditingController();
  final _restyleSeed = TextEditingController();

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _status = {};
  List<Map<String, dynamic>> _gallery = [];
  List<Map<String, dynamic>>? _imageGallery;

  String _tab = 'create';

  // Condition inputs for the picture/clip conditioned tabs.
  Map<String, dynamic>? _firstFrame;
  Map<String, dynamic>? _lastFrame;
  final List<Map<String, dynamic>> _refs = [];
  Map<String, dynamic>? _clip;
  bool _keepLast = true;

  bool _preparing = false;
  String _prepText = 'Preparing…';

  // Restyle (Cosmos3 Sim-Transfer) state.
  Map<String, dynamic> _restyleStatus = {};
  bool _restyling = false;
  String? _restyleResult;

  final _promptStore = CreatePromptStore();
  bool _generating = false;
  bool _cancelRequested = false;
  int _genId = 0;
  double? _progressValue;
  String _progressText = 'Generating…';
  int _elapsed = 0;

  bool _showNegative = false;
  double _duration = 5;
  String _aspectRatio = '16:9';

  // Sheet player state.
  VideoPlayerController? _sheetController;
  bool _sheetReady = false;
  String? _sheetInitError;
  VoidCallback? _sheetRefresh;
  bool _sheetListenerAttached = false;

  static const _aspectRatios = ['16:9', '9:16', '1:1', '4:3'];

  @override
  void initState() {
    super.initState();
    _load();
    CreateActions.instance.videoHandoff.addListener(_onVideoHandoff);
    CreateActions.instance.promptFill.addListener(_onPromptFill);
  }

  void _onVideoHandoff() {
    final h = CreateActions.instance.videoHandoff.value;
    if (h == null || !mounted) return;
    setState(() {
      _tab = h.videoTab;
      if (h.firstFrame != null) _firstFrame = h.firstFrame;
      if (h.clip != null) _clip = h.clip;
    });
    final label = _vidTabs.firstWhere((t) => t.id == h.videoTab, orElse: () => _vidTabs.first).label;
    toast(context, h.videoTab == 'continue' ? 'Clip ready to continue' : 'Ready in $label');
  }

  void _onPromptFill() {
    final h = CreateActions.instance.promptFill.value;
    if (h == null || h.kind != 'video' || !mounted) return;
    setState(() {
      _prompt.text = h.text;
      _prompt.selection = TextSelection.collapsed(offset: h.text.length);
    });
  }

  void _applyVideoPreset(Map<String, dynamic> p) {
    setState(() {
      final w = p['width'] is num ? (p['width'] as num).toDouble() : null;
      final h = p['height'] is num ? (p['height'] as num).toDouble() : null;
      if (w != null && h != null && h > 0) {
        final r = w / h;
        _aspectRatio = r >= 1.45 ? '16:9' : (r >= 1.05 ? '4:3' : (r < 0.8 ? '9:16' : '1:1'));
      }
      if (p['durationSeconds'] is num) _duration = (p['durationSeconds'] as num).toDouble().clamp(1.0, 10.0);
    });
  }

  @override
  void dispose() {
    CreateActions.instance.videoHandoff.removeListener(_onVideoHandoff);
    CreateActions.instance.promptFill.removeListener(_onPromptFill);
    _prompt.dispose();
    _negative.dispose();
    _restyleSeed.dispose();
    _sheetController?.dispose();
    _sheetController = null;
    super.dispose();
  }

  bool get _loaded => _status['loaded'] == true;
  bool _cap(String k) => _status[k] == true;

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final results = await Future.wait([api.videoStatus(), api.videoGallery()]);
      Map<String, dynamic> restyle = {};
      try {
        restyle = await api.videoRestyleStatus();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _status = results[0] as Map<String, dynamic>;
        _gallery = (results[1] as List).cast<Map<String, dynamic>>();
        _restyleStatus = restyle;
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
    final total = p['total_steps'] ?? p['total'];
    if (step is num && total is num && total > 0) {
      return (step / total).clamp(0.0, 1.0);
    }
    return null;
  }

  Future<void> _ensureImageGallery() async {
    if (_imageGallery != null) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      _imageGallery = await api.imageGallery();
    } catch (_) {
      _imageGallery = [];
    }
  }

  String _mimeFor(String url) {
    final low = url.toLowerCase();
    if (low.contains('.jpg') || low.contains('.jpeg')) return 'image/jpeg';
    if (low.contains('.webp')) return 'image/webp';
    return 'image/png';
  }

  Future<String> _frameDataUrl(StudioApi api, Map<String, dynamic> item) async {
    final url = (item['url'] ?? '').toString();
    if (url.isEmpty) throw StudioApiException('That picture has no file on the server.');
    final bytes = await api.fetchBytes(url);
    return 'data:${_mimeFor(url)};base64,${base64Encode(bytes)}';
  }

  Future<void> _start() async {
    final api = context.read<AppState>().api;
    if (api == null || _generating || _preparing) return;
    final tab = _tab;
    if (tab == 'train' || tab == 'restyle') return;
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) {
      toast(context, 'Describe the video first');
      return;
    }
    unawaited(_promptStore.recordPrompt('video', prompt));
    if (!_loaded) {
      toast(context, 'Load a video model in Studio first');
      return;
    }
    if (tab == 'animate' && _firstFrame == null) {
      toast(context, 'Pick the first frame picture first');
      return;
    }
    if (tab == 'reference' && _refs.isEmpty) {
      toast(context, 'Pick at least one reference picture');
      return;
    }
    if (tab == 'continue' && _clip == null) {
      toast(context, 'Pick a clip to continue');
      return;
    }

    final id = ++_genId;
    setState(() {
      _preparing = tab != 'create';
      _prepText = 'Preparing…';
      _generating = true;
      _cancelRequested = false;
      _progressValue = null;
      _progressText = 'Generating…';
      _elapsed = 0;
      _error = null;
    });

    final body = <String, dynamic>{
      'prompt': prompt,
      if (_negative.text.trim().isNotEmpty) 'negative_prompt': _negative.text.trim(),
      'duration_s': _duration.round(),
      'aspect_ratio': _aspectRatio,
    };

    try {
      switch (tab) {
        case 'animate':
          if (mounted) setState(() => _prepText = 'Loading the first frame…');
          body['first_frame'] = await _frameDataUrl(api, _firstFrame!);
          if (_lastFrame != null && _cap('supports_last_frame')) {
            if (mounted) setState(() => _prepText = 'Loading the last frame…');
            body['last_frame'] = await _frameDataUrl(api, _lastFrame!);
          }
        case 'reference':
          if (mounted) setState(() => _prepText = 'Loading reference pictures…');
          final urls = <String>[];
          for (final r in _refs) {
            urls.add(await _frameDataUrl(api, r));
          }
          body['reference_images'] = urls;
        case 'continue':
          if (mounted) setState(() => _prepText = 'Loading the clip…');
          final cid = (_clip!['id'] ?? '').toString();
          final bytes = await api.fetchBytes('/api/inference/video/gallery/$cid/file');
          body['continuation_video'] = 'data:video/mp4;base64,${base64Encode(bytes)}';
          body['continued_from'] = cid;
          body['continuation_keep'] = _keepLast ? 'last' : 'first';
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _preparing = false;
        _generating = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
      return;
    }
    if (!mounted) return;
    setState(() => _preparing = false);

    try {
      await api.videoGenerate(body);
      if (!mounted || id != _genId) return;
      // Poll for completion, up to 300 s.
      var polls = 0;
      final start = DateTime.now();
      final deadline = start.add(const Duration(seconds: 300));
      while (DateTime.now().isBefore(deadline)) {
        if (_cancelRequested || id != _genId) break;
        await Future.delayed(const Duration(seconds: 2));
        if (!mounted || id != _genId || _cancelRequested) break;
        Map<String, dynamic> p;
        try {
          p = await api.videoProgress();
        } catch (_) {
          continue;
        }
        polls++;
        if (mounted && id == _genId) {
          setState(() {
            _elapsed = DateTime.now().difference(start).inSeconds;
            _progressValue = _fractionFrom(p);
            final step = p['step'];
            final total = p['total_steps'];
            _progressText = (step is num && total is num)
                ? 'Generating… step $step/$total'
                : 'Generating… ${_elapsed}s';
          });
        }
        final err = p['error']?.toString();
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
        final statusStr = (p['status'] ?? p['state'] ?? '').toString().toLowerCase();
        if (const {'done', 'complete', 'completed', 'idle', 'failed', 'error'}.contains(statusStr)) {
          break;
        }
        final active = p['active'] ?? p['running'];
        if (polls >= 1 && active == false) break;
        if (p['images'] is List && (p['images'] as List).isNotEmpty) break;
        if (p['videos'] is List && (p['videos'] as List).isNotEmpty) break;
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
  }

  Future<void> _restyle() async {
    final api = context.read<AppState>().api;
    if (api == null || _restyling) return;
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) {
      toast(context, 'Describe the style first');
      return;
    }
    if (_clip == null) {
      toast(context, 'Pick a clip to restyle');
      return;
    }
    if (_restyleStatus['available'] != true) {
      toast(context, 'Restyle is not set up on the host');
      return;
    }
    final cid = (_clip!['id'] ?? '').toString();
    setState(() {
      _restyling = true;
      _restyleResult = null;
      _progressValue = null;
      _progressText = 'Restyling…';
      _error = null;
    });
    try {
      final bytes = await api.fetchBytes('/api/inference/video/gallery/$cid/file');
      final seed = int.tryParse(_restyleSeed.text.trim());
      await api.videoRestyleStart(videoBytes: bytes, filename: '$cid.mp4', prompt: prompt, seed: seed);
      final deadline = DateTime.now().add(const Duration(minutes: 15));
      while (mounted && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(seconds: 2));
        Map<String, dynamic> p;
        try {
          p = await api.videoRestyleProgress();
        } catch (_) {
          continue;
        }
        final active = p['active'] == true;
        final phase = (p['phase'] ?? '').toString();
        final step = p['step'];
        final total = p['total'];
        final err = p['error'];
        if (mounted) {
          setState(() {
            _progressValue = _fractionFrom(p);
            _progressText = (step is num && total is num && total > 0 && active)
                ? 'Restyling… ${phase.isEmpty ? '' : '$phase · '}step $step/$total'
                : 'Restyling… ${phase.isEmpty ? 'working' : phase}';
          });
        }
        if (err != null && err.toString().isNotEmpty) {
          throw StudioApiException(err.toString());
        }
        if (!active) {
          if (phase == 'done') {
            final id = (p['id'] ?? '').toString();
            if (mounted) {
              setState(() {
                _restyleResult = '/api/inference/video/restyle/$id/output.mp4';
              });
            }
            return;
          }
          if (phase == 'error' || phase == 'cancelled') {
            throw StudioApiException(phase == 'cancelled' ? 'Restyle cancelled' : 'Restyle failed');
          }
          // Idle and not blocking: no active job (phase empty) — stop.
          if (phase.isEmpty) break;
        }
      }
      if (mounted) setState(() => _restyling = false);
    } on StudioApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _restyling = false;
        _error = e.message;
      });
      toast(context, e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _restyling = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _cancelRestyle() async {
    final api = context.read<AppState>().api;
    try {
      await api?.cancelVideoRestyle();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _restyling = false);
  }

  Future<void> _pickImageFromGallery(void Function(Map<String, dynamic>) onPick) async {
    await _ensureImageGallery();
    if (!mounted) return;
    final images = _imageGallery ?? const <Map<String, dynamic>>[];
    if (images.isEmpty) {
      toast(context, 'No images in the Images gallery yet');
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
          const Text('Pick a picture', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: images.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 130,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.9,
            ),
            itemBuilder: (c, i) {
              final item = images[i];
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

  Future<void> _pickClip() async {
    if (_gallery.isEmpty) await _load();
    if (!mounted || _gallery.isEmpty) {
      if (mounted) toast(context, 'No clips in the gallery yet — generate one first');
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
          const Text('Pick a clip', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _gallery.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 150,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.9,
            ),
            itemBuilder: (c, i) {
              final item = _gallery[i];
              final id = (item['id'] ?? '').toString();
              final poster = id.isEmpty ? '' : api.mediaUrl('/api/inference/video/gallery/$id/frame');
              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _clip = item);
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (poster.isEmpty)
                        const Center(child: Icon(Icons.broken_image_outlined))
                      else
                        Image.network(
                          poster,
                          headers: api.mediaHeaders,
                          fit: BoxFit.cover,
                          errorBuilder: (c, e, s) => const Center(child: Icon(Icons.broken_image_outlined)),
                        ),
                      const Center(
                        child: Icon(Icons.play_circle_filled_rounded, size: 32, color: Colors.white),
                      ),
                    ],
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

  Future<void> _cancel() async {
    final api = context.read<AppState>().api;
    _cancelRequested = true;
    try {
      await api?.cancelVideoGenerate();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _generating = false);
  }

  Future<void> _openVideoSheet(Map<String, dynamic> item) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    final url = (item['url'] ?? '').toString();
    if (url.isEmpty) return;
    final id = (item['id'] ?? '').toString();

    _sheetController?.dispose();
    _sheetController = VideoPlayerController.networkUrl(
      Uri.parse(api.mediaUrl(url)),
      httpHeaders: api.mediaHeaders,
    );
    _sheetReady = false;
    _sheetInitError = null;
    _sheetListenerAttached = false;

    try {
      await _sheetController!.initialize();
      _sheetReady = true;
    } catch (e) {
      _sheetInitError = e.toString();
    }
    if (!mounted) {
      _sheetController?.dispose();
      _sheetController = null;
      return;
    }

    await showStudioSheet(
      context: context,
      scroll: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          _sheetRefresh = () {
            if (mounted) setSheetState(() {});
          };
          final controller = _sheetController;
          if (controller != null && !_sheetListenerAttached) {
            _sheetListenerAttached = true;
            controller.addListener(() => _sheetRefresh?.call());
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_sheetInitError != null)
                ErrorBox(_sheetInitError!)
              else if (controller == null || !_sheetReady)
                const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()))
              else
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: AspectRatio(
                        aspectRatio: controller.value.aspectRatio,
                        child: VideoPlayer(controller),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: controller.value.duration.inMilliseconds > 0
                            ? controller.value.position.inMilliseconds /
                                controller.value.duration.inMilliseconds
                            : null,
                      ),
                    ),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: const CircleBorder(),
                        child: IconButton(
                          icon: Icon(
                            controller.value.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () {
                            if (controller.value.isPlaying) {
                              controller.pause();
                            } else {
                              controller.play();
                            }
                            setSheetState(() {});
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 14),
              KVRow('Prompt', (item['prompt'] ?? '').toString()),
              if ((item['negative_prompt'] ?? '').toString().isNotEmpty)
                KVRow('Negative', (item['negative_prompt'] ?? '').toString()),
              KVRow('Size', '${item['width'] ?? '?'}×${item['height'] ?? '?'}'),
              KVRow('Duration', '${item['duration_s'] ?? '—'} s'),
              KVRow('FPS', '${item['fps'] ?? '—'}'),
              KVRow('Frames', '${item['num_frames'] ?? '—'}'),
              KVRow('Created', (item['created_at'] ?? '').toString()),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Save'),
                      onPressed: () => saveMediaBytes(
                        context,
                        api,
                        url: url,
                        fileName: '${id.isEmpty ? 'video' : id}.mp4',
                        mimeType: 'video/mp4',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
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
                            title: const Text('Delete video?'),
                            content: const Text('This removes it from the gallery on the server.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(dctx, true), child: const Text('Delete')),
                            ],
                          ),
                        );
                        if (confirmed != true) return;
                        try {
                          await api.deleteVideo(id);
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
          );
        },
      ),
    );

    // Sheet closed: pause and dispose the controller.
    try {
      await _sheetController?.pause();
    } catch (_) {}
    _sheetController?.dispose();
    _sheetController = null;
    _sheetListenerAttached = false;
    _sheetRefresh = null;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final api = app.api;
    if (api == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
    final repo = (_status['repo_id'] ?? '').toString();
    final family = (_status['family'] ?? '').toString();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const SizedBox(height: 4),
        buildToolChipWrap<_VidTab>(
          items: _vidTabs,
          selectedId: _tab,
          idOf: (t) => t.id,
          labelOf: (t) => t.label,
          iconOf: (t) => t.icon,
          onSelected: (id) => setState(() => _tab = id),
        ),
        CompactModelStatusBar(
          title: 'Video model',
          icon: Icons.movie_creation_outlined,
          loaded: _loaded,
          repo: repo,
          family: family,
          families: families,
          onRefresh: _load,
          loadEndpoint: '/api/inference/video/load',
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ErrorBox(_error!, onRetry: _load),
        ],
        ..._tabBody(api),
        if (_generating && !_preparing) ...[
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
        SectionHeader('Gallery', trailing: '(${_gallery.length})'),
        if (_loading)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else if (_gallery.isEmpty)
          const EmptyState(
            icon: Icons.video_library_outlined,
            title: 'No videos yet',
            message: 'Generate a video above — it will appear here.',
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
              final id = (item['id'] ?? '').toString();
              final poster = id.isEmpty ? '' : api.mediaUrl('/api/inference/video/gallery/$id/frame');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () => _openVideoSheet(item),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            poster.isEmpty
                                ? const Center(child: Icon(Icons.broken_image_outlined))
                                : Image.network(
                                    poster,
                                    headers: api.mediaHeaders,
                                    fit: BoxFit.cover,
                                    loadingBuilder: (c, child, progress) => progress == null
                                        ? child
                                        : const Center(child: CircularProgressIndicator()),
                                    errorBuilder: (c, e, s) => const Center(child: Icon(Icons.broken_image_outlined)),
                                  ),
                            const Center(
                              child: Icon(Icons.play_circle_filled_rounded, size: 40, color: Colors.white),
                            ),
                            Positioned(
                              top: 6,
                              right: 6,
                              child: Tooltip(
                                message: 'Continue this clip',
                                child: Material(
                                  color: Colors.black.withValues(alpha: 0.6),
                                  borderRadius: BorderRadius.circular(8),
                                  child: InkWell(
                                    onTap: () => CreateActions.instance.sendClipToContinue(item),
                                    borderRadius: BorderRadius.circular(8),
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(Icons.forward_rounded, size: 17, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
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
                  Text(
                    '${item['width'] ?? '?'}×${item['height'] ?? '?'} · ${item['duration_s'] ?? '?'}s',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: context.colors.onSurface.withValues(alpha: 0.55)),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }

  // ---- Tab body ------------------------------------------------------------

  List<Widget> _tabBody(StudioApi api) {
    final tab = _vidTabs.firstWhere((t) => t.id == _tab, orElse: () => _vidTabs.first);
    if (_tab == 'train') return [_trainInfo()];
    if (_tab == 'restyle') return _restyleBody(api);

    return [
      const SizedBox(height: 4),
      Text(tab.hint, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.onSurface.withValues(alpha: 0.65))),
      GenerationPresetBar(
        kind: 'video',
        buildCurrentParams: () => {
          'negativePrompt': _negative.text,
          'width': _aspectRatio == '16:9' ? 768 : (_aspectRatio == '9:16' ? 432 : 640),
          'height': _aspectRatio == '16:9' ? 432 : (_aspectRatio == '9:16' ? 768 : 640),
          'durationSeconds': _duration,
          'steps': 8,
          'guidance': 1.0,
        },
        onApply: (p, _) => _applyVideoPreset(p),
      ),
      const SizedBox(height: 6),
      if (_tab == 'animate') ...[
        if (_loaded && !_cap('supports_first_frame')) _capNote('This model does not take a first frame — use Create instead.'),
        _frameCard(api, first: true),
        if (_cap('supports_last_frame') || !_loaded) ...[const SizedBox(height: 8), _frameCard(api, first: false)],
        const SizedBox(height: 10),
      ],
      if (_tab == 'reference') ...[
        if (_loaded && !_cap('supports_references')) _capNote('This model does not take reference pictures — use Create or Animate.'),
        _refsCard(api),
        const SizedBox(height: 10),
      ],
      if (_tab == 'continue') ...[
        if (_loaded && !_cap('supports_video_continuation')) _capNote('This model does not continue existing clips.'),
        _clipCard(api),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Carry the last frames'),
              selected: _keepLast,
              onSelected: (_) => setState(() => _keepLast = true),
            ),
            ChoiceChip(
              label: const Text('Carry the first frames'),
              selected: !_keepLast,
              onSelected: (_) => setState(() => _keepLast = false),
            ),
          ],
        ),
        const SizedBox(height: 10),
      ],
      TextField(
        controller: _prompt,
        minLines: 2,
        maxLines: 5,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: switch (_tab) {
            'animate' => 'Describe the motion or what happens…',
            'reference' => 'Describe the clip these pictures should inspire…',
            'continue' => 'Describe what happens next…',
            _ => 'Describe the video…',
          },
          border: const OutlineInputBorder(),
        ),
      ),
      PromptAssistStrip(
        controller: _prompt,
        kind: 'video',
        onChanged: () => setState(() {}),
      ),
      const SizedBox(height: 4),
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
      Row(
        children: [
          const Text('Duration', style: TextStyle(fontSize: 13)),
          const SizedBox(width: 8),
          Expanded(
            child: Slider(
              value: _duration,
              min: 1,
              max: 10,
              divisions: 9,
              label: '${_duration.round()} s',
              onChanged: (v) => setState(() => _duration = v),
            ),
          ),
          SizedBox(width: 44, child: Text('${_duration.round()} s', textAlign: TextAlign.end)),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: _aspectRatios.map((ar) {
          return ChoiceChip(
            label: Text(ar),
            selected: _aspectRatio == ar,
            onSelected: (_) => setState(() => _aspectRatio = ar),
          );
        }).toList(),
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        icon: Icon(switch (_tab) {
          'animate' => Icons.movie_filter_rounded,
          'reference' => Icons.collections_bookmark_rounded,
          'continue' => Icons.forward_rounded,
          _ => Icons.play_circle_filled_rounded,
        }),
        label: Text(switch (_tab) {
          'animate' => 'Animate',
          'reference' => 'Generate from references',
          'continue' => 'Continue clip',
          _ => 'Generate',
        }),
        onPressed: (_generating || _preparing || !_loaded || _prompt.text.trim().isEmpty) ? null : _start,
        ),
      ),
    ];
  }

  Widget _capNote(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, size: 16),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 12.5))),
        ],
      ),
    );
  }

  Widget _frameCard(StudioApi api, {required bool first}) {
    final item = first ? _firstFrame : _lastFrame;
    final url = (item?['url'] ?? '').toString();
    final title = first ? 'First frame' : 'Last frame (optional)';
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
                  ? Icon(Icons.image_outlined, color: context.colors.onSurface.withValues(alpha: 0.45))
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
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                const SizedBox(height: 2),
                Text(
                  url.isEmpty ? 'Pick a picture from the Images gallery' : 'Tap to change',
                  style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.6)),
                ),
              ],
            ),
          ),
          if (url.isNotEmpty)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: () => setState(() {
                if (first) {
                  _firstFrame = null;
                } else {
                  _lastFrame = null;
                }
              }),
            ),
          FilledButton.tonal(
            onPressed: () => _pickImageFromGallery((picked) {
              if (!mounted) return;
              setState(() {
                if (first) {
                  _firstFrame = picked;
                } else {
                  _lastFrame = picked;
                }
              });
            }),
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
                child: Text('Reference pictures', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
              ),
              FilledButton.tonal(
                onPressed: _refs.length >= 4
                    ? null
                    : () => _pickImageFromGallery((picked) {
                          if (!mounted) return;
                          if (!_refs.any((r) => r['id'] == picked['id'])) {
                            setState(() => _refs.add(picked));
                          }
                        }),
                child: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_refs.isEmpty)
            Text(
              'Add up to 4 pictures the model should draw on (subject, style, motion).',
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

  Widget _clipCard(StudioApi api) {
    final id = (_clip?['id'] ?? '').toString();
    final poster = id.isEmpty ? '' : api.mediaUrl('/api/inference/video/gallery/$id/frame');
    return StudioCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 84,
              height: 56,
              child: poster.isEmpty
                  ? Icon(Icons.video_library_outlined, color: context.colors.onSurface.withValues(alpha: 0.45))
                  : Image.network(
                      poster,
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
                const Text('Clip', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                const SizedBox(height: 2),
                Text(
                  id.isEmpty ? 'Pick a clip from the Video gallery' : ((_clip?['prompt'] ?? '').toString().isEmpty ? 'Tap to change' : (_clip!['prompt'] ?? '').toString()),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.65)),
                ),
              ],
            ),
          ),
          if (id.isNotEmpty)
            IconButton(
              tooltip: 'Remove clip',
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: () => setState(() => _clip = null),
            ),
          FilledButton.tonal(
            onPressed: _pickClip,
            child: Text(id.isEmpty ? 'Choose' : 'Change'),
          ),
        ],
      ),
    );
  }

  Widget _trainInfo() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: 14),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Video training', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              SizedBox(height: 6),
              Text(
                'Studio trains video LoRAs from the Train tab: pick the video recipe and your clips or frames there. '
                'This Video page covers inference — Create, Animate, Reference, Continue and Restyle.',
                style: TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _restyleBody(StudioApi api) {
    final available = _restyleStatus['available'] == true;
    final reason = (_restyleStatus['reason'] ?? '').toString();
    final missing = _restyleStatus['missing'] is List
        ? (_restyleStatus['missing'] as List).map((e) => e.toString()).join(', ')
        : '';
    return [
      const SizedBox(height: 10),
      const Text(
        'Redraw a clip in another style with Cosmos3-Nano Sim-Transfer (edges in, new look out).',
        style: TextStyle(fontSize: 12.5, height: 1.35),
      ),
      const SizedBox(height: 12),
      StudioCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StatusPill(
              label: available ? 'Ready' : 'Not set up',
              color: available ? StudioColors.success : StudioColors.warning,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                available
                    ? 'Restyle is ready on the host. Pick a clip, describe the style and run it.'
                    : '${reason.isEmpty ? 'Restyle needs the Cosmos3-Nano-Sim-Transfer weights and a Cosmos3-capable sd.cpp server on the Studio host.' : reason}'
                        '${missing.isNotEmpty ? ' (missing: $missing)' : ''} Open Studio on the Mac, Video → Restyle, and set it up once — then come back here.',
                style: const TextStyle(fontSize: 13, height: 1.35),
              ),
            ),
          ],
        ),
      ),
      if (available) ...[
        const SizedBox(height: 10),
        _clipCard(api),
        const SizedBox(height: 10),
        TextField(
          controller: _prompt,
          minLines: 2,
          maxLines: 5,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Describe the style — e.g. a watercolor painting, a snowy night…',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _restyleSeed,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            hintText: 'Seed (blank = random)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.palette_outlined),
          label: const Text('Restyle clip'),
          onPressed: (_restyling || _prompt.text.trim().isEmpty || _clip == null) ? null : _restyle,
        ),
        if (_restyling) ...[
          const SizedBox(height: 12),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: _progressValue),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: Text(_progressText, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    TextButton(onPressed: _cancelRestyle, child: const Text('Cancel')),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_restyleResult != null) ...[
          const SizedBox(height: 12),
          StudioCard(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: StudioColors.success),
                const SizedBox(width: 10),
                const Expanded(child: Text('Restyled clip is ready')),
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Play'),
                  onPressed: () => _openVideoSheet({
                    'url': _restyleResult,
                    'prompt': _prompt.text.trim(),
                  }),
                ),
              ],
            ),
          ),
        ],
      ],
    ];
  }
}
