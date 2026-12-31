import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class VideoPage extends StatefulWidget {
  const VideoPage({super.key});

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  final _prompt = TextEditingController();
  final _negative = TextEditingController();

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _status = {};
  List<Map<String, dynamic>> _gallery = [];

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
  }

  @override
  void dispose() {
    _prompt.dispose();
    _negative.dispose();
    _sheetController?.dispose();
    _sheetController = null;
    super.dispose();
  }

  bool get _loaded => _status['loaded'] == true;

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final results = await Future.wait([api.videoStatus(), api.videoGallery()]);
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
    final repo = (_status['repo_id'] ?? '').toString();
    final family = (_status['family'] ?? '').toString();

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        SectionHeader(
          'Video model',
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
                          ? (repo.isNotEmpty ? repo : (family.isNotEmpty ? family : 'Video model loaded'))
                          : 'Load a video model in Unsloth Studio on your Mac (Video tab), then tap refresh.',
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
            hintText: 'Describe the video…',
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
                onChanged: _loaded ? (v) => setState(() => _duration = v) : null,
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
              onSelected: _loaded ? (_) => setState(() => _aspectRatio = ar) : null,
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.play_circle_filled_rounded),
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
}
