import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/audio_format.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Audio tab: text-to-speech, speech-to-text transcription, and recent audio.
class AudioPage extends StatefulWidget {
  const AudioPage({super.key});

  @override
  State<AudioPage> createState() => _AudioPageState();
}

class _AudioPageState extends State<AudioPage> with AutomaticKeepAliveClientMixin {
  final _player = AudioPlayer();
  final _speechText = TextEditingController();
  final _speechLang = TextEditingController();
  final _sttLang = TextEditingController();

  String _mode = 'speech';
  bool _loading = false;
  List<Map<String, dynamic>> _voices = [];
  List<String> _formats = const ['wav', 'mp3', 'flac', 'opus', 'aac'];
  Map<String, dynamic> _stt = {};
  List<Map<String, dynamic>> _catalogModels = [];
  List<Map<String, dynamic>> _gallery = [];

  // Speech state.
  String? _voiceId;
  String _format = 'wav';
  double _speed = 1.0;
  bool _speechBusy = false;
  String? _speechError;
  Uint8List? _lastBytes;
  String? _lastUrl;
  String _lastFormat = 'wav';

  // Transcribe state.
  Uint8List? _pickedBytes;
  String? _pickedName;
  int? _pickedSize;
  String? _sttModel;
  bool _transBusy = false;
  String? _transError;
  String? _transcript;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _player.dispose();
    _speechText.dispose();
    _speechLang.dispose();
    _sttLang.dispose();
    super.dispose();
  }

  StudioApi? get _api => context.read<AppState>().api;

  Future<void> _load() async {
    final api = _api;
    if (api == null) return;
    setState(() => _loading = true);
    try {
      _voices = await api.audioVoices();
    } catch (_) {
      _voices = [];
    }
    try {
      final f = await api.audioFormats();
      if (f.isNotEmpty) _formats = f;
    } catch (_) {}
    try {
      _stt = await api.audioSttStatus();
    } catch (_) {
      _stt = {};
    }
    try {
      final cat = await api.audioCatalog();
      final models = cat['models'];
      if (models is List) {
        _catalogModels = [
          for (final m in models) if (m is Map) Map<String, dynamic>.from(m),
        ];
      }
    } catch (_) {}
    try {
      _gallery = await api.audioGallery(limit: 40);
    } catch (_) {}
    if (!mounted) return;
    if (_formats.contains(_format) == false && _formats.isNotEmpty) _format = _formats.first;
    final sttModels = _sttModels;
    if (sttModels.isNotEmpty) {
      final def = (_stt['default_model'] ?? '').toString();
      _sttModel = sttModels.contains(def) ? def : sttModels.first;
    }
    setState(() => _loading = false);
  }

  Future<void> _reloadGallery() async {
    final api = _api;
    if (api == null) return;
    try {
      final g = await api.audioGallery(limit: 40);
      if (mounted) setState(() => _gallery = g);
    } catch (_) {}
  }

  List<String> get _sttModels {
    final m = _stt['models'];
    if (m is List) return m.map((e) => '$e').where((e) => e.isNotEmpty).toList();
    return const [];
  }

  List<String> get _downloadedModels {
    final t = _stt['transformers'];
    if (t is Map) {
      final d = t['downloaded_models'];
      if (d is List) return d.map((e) => '$e').where((e) => e.isNotEmpty).toList();
    }
    return const [];
  }

  // ---------------------------------------------------------------------------
  // Playback helpers
  // ---------------------------------------------------------------------------

  /// Plays downloaded audio. iOS's AVPlayer cannot identify a temp file with
  /// no extension ("Failed to set playerItem"), so on Apple platforms the
  /// bytes are written to a temp file carrying the real container extension.
  Future<void> _playBytes(Uint8List bytes, {String? fmt, String? mime}) async {
    final ext = audioExtFor(fmt: fmt, mime: mime, bytes: bytes);
    final type = audioMimeForExt(ext);
    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS)) {
      // Write a temp file that carries the real extension: AVPlayer needs it.
      final dir = Directory('${Directory.systemTemp.path}/unsloth_audio');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/clip_${DateTime.now().microsecondsSinceEpoch}.$ext');
      await file.writeAsBytes(bytes, flush: true);
      await _player.play(DeviceFileSource(file.path, mimeType: type));
    } else {
      await _player.play(BytesSource(bytes, mimeType: type));
    }
  }

  /// Fetches [url] with the API's auth headers, then plays the bytes.
  /// audioplayers' UrlSource takes no headers, so download first.
  Future<void> _playUrl(StudioApi api, String url, {String? fmt}) async {
    final resp = await http.get(Uri.parse(url), headers: api.mediaHeaders);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StudioApiException('Could not download audio (HTTP ${resp.statusCode})');
    }
    final mime = resp.headers['content-type'];
    await _playBytes(resp.bodyBytes, fmt: fmt, mime: mime);
  }

  Future<void> _speak() async {
    final api = _api;
    if (api == null || _speechBusy) return;
    final text = _speechText.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _speechBusy = true;
      _speechError = null;
    });
    try {
      final body = <String, dynamic>{
        'input': text,
        'response_format': _format,
        'speed': _speed,
        if (_voiceId != null && _voiceId!.isNotEmpty) 'voice': _voiceId,
        if (_speechLang.text.trim().isNotEmpty) 'language': _speechLang.text.trim(),
      };
      final res = await api.audioSpeech(body);
      if (res is Uint8List) {
        _lastBytes = res;
        _lastUrl = null;
        _lastFormat = _format;
        await _playBytes(res, fmt: _format);
      } else if (res is Map) {
        final m = Map<String, dynamic>.from(res);
        final rawUrl = (m['url'] ?? m['file_url'] ?? m['audio_url'])?.toString();
        if (rawUrl != null && rawUrl.isNotEmpty) {
          _lastBytes = null;
          _lastUrl = api.mediaUrl(rawUrl);
          _lastFormat = _format;
          await _playUrl(api, _lastUrl!, fmt: _format);
        } else if (m['id'] != null && m['id'].toString().isNotEmpty) {
          _lastBytes = null;
          _lastUrl = api.mediaUrl('/api/inference/audio/gallery/${m['id']}/file');
          _lastFormat = _format;
          await _playUrl(api, _lastUrl!, fmt: _format);
        } else {
          throw StudioApiException('The server returned no audio.');
        }
      } else {
        throw StudioApiException('Unexpected response from the speech endpoint.');
      }
      await _reloadGallery();
    } catch (e) {
      if (mounted) {
        setState(() => _speechError = e is StudioApiException ? e.message : e.toString());
        toast(context, 'Speech failed: $_speechError');
      }
    } finally {
      if (mounted) setState(() => _speechBusy = false);
    }
  }

  Future<void> _playAgain() async {
    final api = _api;
    if (api == null) return;
    try {
      if (_lastBytes != null) {
        await _playBytes(_lastBytes!, fmt: _lastFormat);
      } else if (_lastUrl != null) {
        await _playUrl(api, _lastUrl!, fmt: _lastFormat);
      }
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : '$e');
    }
  }

  // ---------------------------------------------------------------------------
  // Transcribe
  // ---------------------------------------------------------------------------

  Future<void> _pickFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['wav', 'mp3', 'm4a', 'flac', 'ogg', 'opus', 'aac', 'mp4', 'webm'],
    );
    if (files.isEmpty) return;
    final file = files.first;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _pickedBytes = bytes;
      _pickedName = file.name;
      _pickedSize = file.lengthSync() ?? bytes.length;
      _transError = null;
      _transcript = null;
    });
  }

  Future<void> _transcribe() async {
    final api = _api;
    if (api == null || _transBusy || _pickedBytes == null) return;
    setState(() {
      _transBusy = true;
      _transError = null;
    });
    try {
      final input = await api.audioUploadInput(_pickedBytes!, _pickedName ?? 'audio.wav');
      final rawId = input['id'] ?? input['input_id'] ?? (input['input'] is Map ? (input['input'] as Map)['id'] : null);
      if (rawId == null || rawId.toString().isEmpty) {
        throw StudioApiException('The server did not return an input id');
      }
      final lang = _sttLang.text.trim();
      final res = await api.audioTranscribeInput(
        rawId.toString(),
        model: _sttModel,
        language: lang.isEmpty ? null : lang,
      );
      final text = (res['text'] ?? res['transcript'] ?? res['result'] ?? '').toString();
      if (mounted) setState(() => _transcript = text);
    } catch (e) {
      if (mounted) setState(() => _transError = e is StudioApiException ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => _transBusy = false);
    }
  }

  Future<void> _deleteGalleryItem(String id) async {
    final api = _api;
    if (api == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete audio?'),
        content: const Text('This removes the clip from the server gallery.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api.deleteAudio(id);
      await _reloadGallery();
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : '$e');
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = context.watch<AppState>();
    final api = app.api;
    if (api == null) {
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: const [
          EmptyState(
            icon: Icons.graphic_eq_rounded,
            title: 'No server connected',
            message: 'Connect to a server first.',
          ),
        ],
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'speech', label: Text('Speech'), icon: Icon(Icons.record_voice_over_rounded)),
            ButtonSegment(value: 'transcribe', label: Text('Transcribe'), icon: Icon(Icons.transcribe_rounded)),
          ],
          selected: {_mode},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),
        if (_loading) ...[
          const SizedBox(height: 14),
          const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))),
        ],
        if (_mode == 'speech') _buildSpeech(api) else _buildTranscribe(api),
        if (_gallery.isNotEmpty) ...[
          SectionHeader('Recent audio', trailing: '${_gallery.length}'),
          for (final item in _gallery.take(8)) _buildGalleryRow(api, item),
        ],
        if (_catalogModels.isNotEmpty) ...[
          const SectionHeader('Models on server'),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final m in _catalogModels.take(6))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            (m['display_name'] ?? m['name'] ?? m['id'] ?? 'Model').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        if ((m['task'] ?? '').toString().isNotEmpty)
                          Text(
                            m['task'].toString(),
                            style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSpeech(StudioApi api) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        TextField(
          controller: _speechText,
          minLines: 3,
          maxLines: 8,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Type what you want spoken…',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        const Text('Voice', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        if (_voices.isEmpty)
          Text(
            'No saved voices — the server default voice will be used.',
            style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.55)),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Default'),
                selected: _voiceId == null,
                showCheckmark: false,
                onSelected: (_) => setState(() => _voiceId = null),
              ),
              for (final v in _voices)
                ChoiceChip(
                  label: Text((v['name'] ?? v['label'] ?? v['id'] ?? 'Voice').toString()),
                  selected: _voiceId == (v['id'] ?? v['name']).toString(),
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _voiceId = (v['id'] ?? v['name']).toString()),
                ),
            ],
          ),
        const SizedBox(height: 12),
        const Text('Format', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final f in _formats)
              ChoiceChip(
                label: Text(f.toUpperCase()),
                selected: _format == f,
                showCheckmark: false,
                onSelected: (_) => setState(() => _format = f),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Speed ×${_speed.toStringAsFixed(2)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(
              flex: 3,
              child: Slider(
                value: _speed,
                min: 0.5,
                max: 2.0,
                divisions: 15,
                label: '×${_speed.toStringAsFixed(2)}',
                onChanged: (v) => setState(() => _speed = v),
              ),
            ),
          ],
        ),
        TextField(
          controller: _speechLang,
          decoration: const InputDecoration(
            hintText: 'Language (optional, e.g. en)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          icon: const Icon(Icons.graphic_eq_rounded),
          label: const Text('Speak'),
          onPressed: _speechBusy || _speechText.text.trim().isEmpty ? null : _speak,
        ),
        if (_speechBusy) ...[
          const SizedBox(height: 10),
          const Text('Generating speech…', style: TextStyle(fontSize: 12.5)),
        ],
        if (_speechError != null) ...[
          const SizedBox(height: 10),
          ErrorBox(_speechError!, onRetry: _speak),
        ],
        if (_lastBytes != null || _lastUrl != null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play again'),
                onPressed: _playAgain,
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.stop_rounded),
                label: const Text('Stop'),
                onPressed: () => _player.stop(),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildTranscribe(StudioApi api) {
    final available = _stt['available'] == true;
    final defModel = (_stt['default_model'] ?? '').toString();
    final models = _sttModels;
    final downloaded = _downloadedModels;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Row(
          children: [
            StatusPill(
              label: available ? 'Available' : 'Unavailable',
              color: available ? StudioColors.success : StudioColors.warning,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                defModel.isNotEmpty ? 'Default model: $defModel' : 'No default model reported',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
        if (models.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Models: ${models.join(', ')}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.6)),
          ),
        ],
        if (downloaded.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            'Downloaded: ${downloaded.join(', ')}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.6)),
          ),
        ],
        const SizedBox(height: 14),
        OutlinedButton.icon(
          icon: const Icon(Icons.upload_file_rounded),
          label: const Text('Pick audio file'),
          onPressed: _pickFile,
        ),
        if (_pickedName != null) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(
                label: Text(
                  _pickedSize != null ? '$_pickedName · ${Fmt.bytes(_pickedSize!)}' : _pickedName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                deleteIcon: const Icon(Icons.close_rounded, size: 16),
                onDeleted: () => setState(() {
                  _pickedBytes = null;
                  _pickedName = null;
                  _pickedSize = null;
                  _transcript = null;
                }),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _sttLang,
          decoration: const InputDecoration(
            hintText: 'Language (optional, e.g. en)',
            border: OutlineInputBorder(),
          ),
        ),
        if (models.isNotEmpty) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _sttModel,
            decoration: const InputDecoration(labelText: 'STT model', border: OutlineInputBorder()),
            items: [
              for (final m in models) DropdownMenuItem(value: m, child: Text(m, maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _sttModel = v),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          icon: const Icon(Icons.transcribe_rounded),
          label: const Text('Transcribe'),
          onPressed: _transBusy || _pickedBytes == null ? null : _transcribe,
        ),
        if (_transBusy) ...[
          const SizedBox(height: 10),
          const Text('Transcribing… the model may download on first use.', style: TextStyle(fontSize: 12.5)),
        ],
        if (_transError != null) ...[
          const SizedBox(height: 10),
          ErrorBox(_transError!, onRetry: _transcribe),
        ],
        if (_transcript != null && _transcript!.isNotEmpty) ...[
          const SizedBox(height: 12),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(_transcript!, style: const TextStyle(fontSize: 14, height: 1.5)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _transcript!));
                        toast(context, 'Copied');
                      },
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_transcript!.length} chars',
                      style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildGalleryRow(StudioApi api, Map<String, dynamic> item) {
    final id = (item['id'] ?? '').toString();
    final url = (item['url'] ?? '').toString();
    final prompt = (item['prompt'] ?? '').toString();
    final model = (item['model'] ?? '').toString();
    final dur = item['duration_s'];
    final meta = [
      if (dur is num) '${dur.toStringAsFixed(1)}s',
      if (model.isNotEmpty) model,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: StudioCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconButton(
              icon: const Icon(Icons.play_arrow_rounded),
              tooltip: 'Play',
              onPressed: url.isEmpty
                  ? null
                  : () async {
                      try {
                        await _playUrl(api, api.mediaUrl(url));
                      } catch (e) {
                        if (mounted) toast(context, e is StudioApiException ? e.message : '$e');
                      }
                    },
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    prompt.isEmpty ? '(no prompt)' : prompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, height: 1.35),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                    ),
                  ],
                ],
              ),
            ),
            if (id.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded),
                tooltip: 'Delete',
                onPressed: () => _deleteGalleryItem(id),
              ),
          ],
        ),
      ),
    );
  }
}
