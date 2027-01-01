import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../services/create_prompt_store.dart';
import '../core/audio_format.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'create_actions.dart';
import 'create_prompt_sheets.dart';
import 'create_widgets.dart';
import 'media_save.dart';

/// The Audio section, mirroring Studio's Audio page:
/// Speech · Voices · Music · Sounds · Change voice · Edit words ·
/// Clean & split · Transcribe · Train.
class AudioPage extends StatefulWidget {
  const AudioPage({super.key});

  @override
  State<AudioPage> createState() => _AudioPageState();
}

class _AudioTab {
  const _AudioTab(this.id, this.label, this.icon);
  final String id;
  final String label;
  final IconData icon;
}

const _tabs = [
  _AudioTab('speech', 'Speech', Icons.record_voice_over_rounded),
  _AudioTab('voices', 'Voices', Icons.people_alt_outlined),
  _AudioTab('music', 'Music', Icons.music_note_rounded),
  _AudioTab('sounds', 'Sounds', Icons.volume_up_rounded),
  _AudioTab('convert', 'Change voice', Icons.swap_horiz_rounded),
  _AudioTab('edit', 'Edit words', Icons.edit_rounded),
  _AudioTab('clean', 'Clean & split', Icons.cut_rounded),
  _AudioTab('transcribe', 'Transcribe', Icons.transcribe_rounded),
  _AudioTab('train', 'Train', Icons.science_outlined),
];

const _kLabel = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
const _kHint = TextStyle(fontSize: 12.5);

class _AudioPageState extends State<AudioPage> with AutomaticKeepAliveClientMixin {
  final _promptStore = CreatePromptStore();
  final _player = AudioPlayer();
  final List<StreamSubscription<dynamic>> _playerSubs = [];

  // Playback / now-playing bar.
  String? _nowKey;
  String _nowTitle = '';
  bool _playing = false;
  bool _nowLoading = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;

  String _tab = 'speech';
  bool _loading = false;
  String? _loadError;
  bool _uploadBusy = false;
  List<Map<String, dynamic>> _voices = [];
  List<String> _formats = const ['wav', 'mp3', 'flac', 'opus', 'aac'];
  Map<String, dynamic> _stt = {};
  List<Map<String, dynamic>> _catalogModels = [];
  List<Map<String, dynamic>> _gallery = [];

  // Speech.
  final _speechText = TextEditingController();
  final _speechLang = TextEditingController();
  String? _voiceId;
  String _format = 'wav';
  double _speed = 1.0;
  bool _speechBusy = false;
  String? _speechError;
  Uint8List? _lastBytes;
  String? _lastUrl;
  String _lastFormat = 'wav';

  // Shared run state (Music / Sounds / Change voice / Edit words / stems).
  bool _runBusy = false;
  String? _runError;
  String? _runCancelId;
  List<String> _runWarnings = const [];
  String? _runNote;

  // Music.
  final _musicPrompt = TextEditingController();
  final _musicLyrics = TextEditingController();
  bool _musicInstrumental = false;
  double _musicDur = 60;
  int _musicVars = 1;
  String? _musicModel;

  // Sounds.
  final _sfxPrompt = TextEditingController();
  double _sfxDur = 5;

  // Voices.
  final _voiceName = TextEditingController();
  final _voiceTranscript = TextEditingController();
  String? _voiceInputId;
  String? _voiceInputName;
  bool _voiceBusy = false;
  String? _voiceError;

  // Change voice.
  String? _convClipId;
  String? _convInputId;
  String? _convInputName;
  String? _convVoiceId;
  String _convMode = 'speech';
  double _convPitch = 0;
  String _convStyle = 'source';

  // Edit words.
  String? _editClipId;
  String? _editInputId;
  String? _editInputName;
  final _editText = TextEditingController();

  // Clean & split.
  String? _cleanClipId;
  double _trimStart = 0;
  double _trimEnd = 0;
  double _fadeIn = 0;
  double _fadeOut = 0;
  String? _effect;
  double _effectAmount = 0.6;
  String? _background;
  bool _cleanBusy = false;
  String? _cleanError;

  // Transcribe.
  Uint8List? _pickedBytes;
  String? _pickedName;
  int? _pickedSize;
  final _sttLang = TextEditingController();
  String? _sttModel;
  bool _transBusy = false;
  String? _transError;
  String? _transcript;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    CreateActions.instance.promptFill.addListener(_onPromptFill);
    _playerSubs.add(_player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _playing = s == PlayerState.playing);
    }));
    _playerSubs.add(_player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _pos = p);
    }));
    _playerSubs.add(_player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _dur = d);
    }));
    _playerSubs.add(_player.onPlayerComplete.listen((_) {
      if (!mounted) return;
      setState(() {
        _playing = false;
        _nowKey = null;
        _pos = Duration.zero;
        _dur = Duration.zero;
      });
    }));
    _load();
  }

  void _onPromptFill() {
    final h = CreateActions.instance.promptFill.value;
    if (h == null || h.kind != 'audio' || !mounted) return;
    setState(() {
      final controller = _tab == 'music' ? _musicPrompt : (_tab == 'sounds' ? _sfxPrompt : _speechText);
      if (_tab != 'music' && _tab != 'sounds') _tab = 'speech';
      controller.text = h.text;
      controller.selection = TextSelection.collapsed(offset: h.text.length);
    });
  }

  @override
  void dispose() {
    CreateActions.instance.promptFill.removeListener(_onPromptFill);
    for (final sub in _playerSubs) {
      sub.cancel();
    }
    _playerSubs.clear();
    _player.dispose();
    _speechText.dispose();
    _speechLang.dispose();
    _musicPrompt.dispose();
    _musicLyrics.dispose();
    _sfxPrompt.dispose();
    _voiceName.dispose();
    _voiceTranscript.dispose();
    _editText.dispose();
    _sttLang.dispose();
    super.dispose();
  }

  StudioApi? get _api => context.read<AppState>().api;

  Future<void> _load() async {
    final api = _api;
    if (api == null) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    String? firstError;
    try {
      _voices = await api.audioVoices();
    } catch (e) {
      _voices = [];
      firstError ??= e is StudioApiException ? e.message : '$e';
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
    } catch (e) {
      firstError ??= e is StudioApiException ? e.message : '$e';
    }
    if (!mounted) return;
    if (!_formats.contains(_format) && _formats.isNotEmpty) _format = _formats.first;
    final sttModels = _sttModels;
    if (sttModels.isNotEmpty) {
      final def = (_stt['default_model'] ?? '').toString();
      _sttModel = sttModels.contains(def) ? def : sttModels.first;
    }
    final musicModels = _modelsFor('music');
    _musicModel ??= musicModels.isNotEmpty ? musicModels.first['id'].toString() : null;
    if (_convVoiceId == null && _voices.isNotEmpty) _convVoiceId = _voices.first['id']?.toString();
    setState(() {
      _loading = false;
      _loadError = firstError;
    });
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

  List<Map<String, dynamic>> _modelsFor(String workflow) {
    final out = <Map<String, dynamic>>[];
    for (final m in _catalogModels) {
      final w = m['workflows'];
      if (w is List && w.contains(workflow)) out.add(m);
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Playback
  // ---------------------------------------------------------------------------

  /// Plays downloaded audio. iOS's AVPlayer cannot identify a temp file with
  /// no extension ("Failed to set playerItem"), so on Apple platforms the
  /// bytes are written to a temp file carrying the real container extension.
  Future<void> _playBytes(Uint8List bytes, {String? fmt, String? mime}) async {
    final ext = audioExtFor(fmt: fmt, mime: mime, bytes: bytes);
    final type = audioMimeForExt(ext);
    if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS)) {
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
    await _playBytes(resp.bodyBytes, fmt: fmt, mime: resp.headers['content-type']);
  }

  /// Plays [start] under [key], or toggles pause/resume if that clip is loaded.
  Future<void> _toggleClip(String key, String title, Future<void> Function() start) async {
    if (_nowKey == key && !_nowLoading) {
      if (_playing) {
        await _player.pause();
      } else {
        await _player.resume();
      }
      return;
    }
    setState(() {
      _nowKey = key;
      _nowTitle = title;
      _pos = Duration.zero;
      _dur = Duration.zero;
      _nowLoading = true;
    });
    try {
      await _player.stop();
      await start();
    } catch (e) {
      if (mounted) {
        setState(() => _nowKey = null);
        toast(context, e is StudioApiException ? e.message : '$e');
      }
    } finally {
      if (mounted) setState(() => _nowLoading = false);
    }
  }

  Future<void> _stopPlayback() async {
    await _player.stop();
    if (!mounted) return;
    setState(() {
      _nowKey = null;
      _playing = false;
      _pos = Duration.zero;
      _dur = Duration.zero;
    });
  }

  Future<void> _playGalleryItem(StudioApi api, Map<String, dynamic> item) async {
    final id = (item['id'] ?? '').toString();
    final url = (item['url'] ?? '').toString();
    if (url.isEmpty) return;
    await _toggleClip('clip:$id', _clipTitle(item), () => _playUrl(api, api.mediaUrl(url)));
  }

  String _clipTitle(Map<String, dynamic> item) {
    final p = (item['prompt'] ?? '').toString().trim();
    if (p.isNotEmpty) return p;
    final w = (item['workflow'] ?? '').toString();
    final d = item['duration_s'];
    final parts = [if (w.isNotEmpty) w, if (d is num) '${d.toStringAsFixed(1)}s'];
    return parts.isEmpty ? 'Audio clip' : parts.join(' · ');
  }

  String _clipLabel(Map<String, dynamic> item) {
    final p = (item['prompt'] ?? '').toString().trim();
    final d = item['duration_s'];
    final base = p.isEmpty ? (item['workflow'] ?? 'clip').toString() : p;
    final short = base.length > 28 ? '${base.substring(0, 26)}…' : base;
    return d is num ? '$short · ${d.toStringAsFixed(0)}s' : short;
  }

  static String _fmtDur(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  // ---------------------------------------------------------------------------
  // Speech
  // ---------------------------------------------------------------------------

  Future<void> _speak() async {
    final sp = _speechText.text.trim();
    if (sp.isNotEmpty) unawaited(_promptStore.recordPrompt('audio', sp));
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
        await _toggleClip('speech', text, () => _playBytes(res, fmt: _format));
      } else if (res is Map) {
        final m = Map<String, dynamic>.from(res);
        final rawUrl = (m['url'] ?? m['file_url'] ?? m['audio_url'])?.toString();
        String? url;
        if (rawUrl != null && rawUrl.isNotEmpty) {
          _lastBytes = null;
          url = api.mediaUrl(rawUrl);
        } else if (m['id'] != null && m['id'].toString().isNotEmpty) {
          _lastBytes = null;
          url = api.mediaUrl('/api/inference/audio/gallery/${m['id']}/file');
        }
        if (url == null) throw StudioApiException('The server returned no audio.');
        _lastUrl = url;
        _lastFormat = _format;
        final u = url;
        await _toggleClip('speech', text, () => _playUrl(api, u, fmt: _format));
      } else {
        throw StudioApiException('Unexpected response from the speech endpoint.');
      }
      await _reloadGallery();
    } catch (e) {
      if (mounted) setState(() => _speechError = e is StudioApiException ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => _speechBusy = false);
    }
  }

  Future<void> _playSpeechAgain() async {
    final api = _api;
    if (api == null) return;
    if (_lastBytes != null) {
      await _toggleClip('speech', 'Speech', () => _playBytes(_lastBytes!, fmt: _lastFormat));
    } else if (_lastUrl != null) {
      await _toggleClip('speech', 'Speech', () => _playUrl(api, _lastUrl!, fmt: _lastFormat));
    }
  }

  // ---------------------------------------------------------------------------
  // Generic run (Music, Sounds, Change voice, Edit words, stems)
  // ---------------------------------------------------------------------------

  Future<void> _run(Map<String, dynamic> body, {String? title}) async {
    final api = _api;
    if (api == null || _runBusy) return;
    final cancelId = 'm${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _runBusy = true;
      _runError = null;
      _runCancelId = cancelId;
      _runWarnings = const [];
      _runNote = null;
    });
    try {
      final res = await api.audioRun({...body, 'cancel_id': cancelId});
      final clips = res['clips'];
      var played = false;
      if (clips is List) {
        for (final c in clips) {
          if (c is! Map) continue;
          final clip = Map<String, dynamic>.from(c);
          if ((clip['role'] ?? 'output').toString() != 'output') continue;
          final url = (clip['url'] ?? '').toString();
          if (url.isEmpty) continue;
          if (!played) {
            played = true;
            await _toggleClip('clip:${clip['id']}', title ?? _clipTitle(clip), () => _playUrl(api, api.mediaUrl(url)));
          }
        }
      }
      final warnings = res['warnings'];
      final w = warnings is List ? warnings.map((e) => '$e').toList() : const <String>[];
      if (mounted) {
        setState(() {
          _runWarnings = w;
          final applied = res['applied'];
          _runNote = [
            if (res['model'] != null) '${res['model']}',
            if (applied is Map && applied.isNotEmpty) 'applied: $applied',
          ].join(' · ');
        });
      }
      await _reloadGallery();
    } catch (e) {
      if (mounted) setState(() => _runError = e is StudioApiException ? e.message : '$e');
    } finally {
      if (mounted) {
        setState(() {
          _runBusy = false;
          _runCancelId = null;
        });
      }
    }
  }

  Future<void> _cancelRun() async {
    final api = _api;
    final id = _runCancelId;
    if (api == null || id == null) return;
    await api.audioCancel(id);
  }

  // ---------------------------------------------------------------------------
  // Uploads
  // ---------------------------------------------------------------------------

  Future<void> _uploadFor(void Function(String id, String name) apply) async {
    final api = _api;
    if (api == null) return;
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['wav', 'mp3', 'm4a', 'flac', 'ogg', 'opus', 'aac', 'mp4', 'webm'],
    );
    if (files.isEmpty) return;
    final f = files.first;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    setState(() => _uploadBusy = true);
    try {
      final inp = await api.audioUploadInput(bytes, f.name);
      final id = (inp['id'] ?? inp['input_id'] ?? '').toString();
      if (id.isEmpty) throw StudioApiException('The server did not return an input id');
      if (mounted) setState(() => apply(id, f.name));
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _uploadBusy = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Voices
  // ---------------------------------------------------------------------------

  Future<void> _createVoice() async {
    final api = _api;
    if (api == null || _voiceBusy) return;
    final name = _voiceName.text.trim();
    if (name.isEmpty || _voiceInputId == null) {
      setState(() => _voiceError = 'Pick a clip and give the voice a name.');
      return;
    }
    setState(() {
      _voiceBusy = true;
      _voiceError = null;
    });
    try {
      await api.audioCreateVoice(name: name, inputId: _voiceInputId!, transcript: _voiceTranscript.text);
      _voiceName.clear();
      _voiceTranscript.clear();
      _voiceInputId = null;
      _voiceInputName = null;
      try {
        _voices = await api.audioVoices();
      } catch (_) {}
      if (mounted) toast(context, 'Voice saved');
    } catch (e) {
      if (mounted) setState(() => _voiceError = e is StudioApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _voiceBusy = false);
    }
  }

  Future<void> _deleteVoice(String id, String name) async {
    final api = _api;
    if (api == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text('This removes the saved voice from the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api.audioDeleteVoice(id);
      _voices = await api.audioVoices();
      if (_convVoiceId == id) _convVoiceId = null;
      if (mounted) setState(() {});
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

  // ---------------------------------------------------------------------------
  // Clean & split
  // ---------------------------------------------------------------------------

  Future<void> _processClip() async {
    final api = _api;
    final id = _cleanClipId;
    if (api == null || id == null || _cleanBusy) return;
    setState(() {
      _cleanBusy = true;
      _cleanError = null;
    });
    try {
      final body = <String, dynamic>{
        if (_trimStart > 0) 'start_s': _trimStart,
        if (_trimEnd > 0) 'end_s': _trimEnd,
        if (_fadeIn > 0) 'fade_in_s': _fadeIn,
        if (_fadeOut > 0) 'fade_out_s': _fadeOut,
        if (_effect != null) 'effect': _effect,
        if (_effect != null) 'amount': _effectAmount,
        if (_background != null) 'background': _background,
        if (_background != null) 'background_level': 0.4,
      };
      await api.audioProcessClip(id, body);
      await _reloadGallery();
      if (mounted) toast(context, 'Saved a cleaned copy');
    } catch (e) {
      if (mounted) setState(() => _cleanError = e is StudioApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _cleanBusy = false);
    }
  }

  Future<void> _separateStems() async {
    final clip = _cleanClipId;
    if (clip == null) {
      setState(() => _runError = 'Pick a clip to split first.');
      return;
    }
    await _run({
      'workflow': 'separate',
      'inputs': {
        'source': {'clip_id': clip},
      },
    }, title: 'Stems');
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
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: const [
          EmptyState(
            icon: Icons.graphic_eq_rounded,
            title: 'No server connected',
            message: 'Connect to a server first.',
          ),
        ],
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _subtabs(),
              if (_loadError != null) ...[
                const SizedBox(height: 12),
                ErrorBox(_loadError!, onRetry: _load),
              ],
              if (_loading) ...[
                const SizedBox(height: 14),
                const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))),
              ],
              ..._tabBody(api),
              if (_tab != 'train' && _gallery.isNotEmpty) ...[
                SectionHeader('Recent audio', trailing: '${_gallery.length}'),
                for (final item in _gallery.take(8)) _buildGalleryRow(api, item),
              ],
              if ((_tab == 'speech' || _tab == 'voices') && _catalogModels.isNotEmpty) ..._modelsCard(),
            ],
          ),
        ),
        if (_nowKey != null) _nowPlayingBar(),
      ],
    );
  }

  List<Widget> _modelsCard() {
    final audioModels = _catalogModels.where((m) => m['workflows'] is List && (m['workflows'] as List).isNotEmpty).take(6).toList();
    if (audioModels.isEmpty) return const [];
    return [
      const SectionHeader('Audio models on server'),
      StudioCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final m in audioModels)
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
                    Text(
                      ((m['workflows'] as List?) ?? const []).join(', '),
                      style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _subtabs() {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: buildToolChipWrap<_AudioTab>(
        items: _tabs,
        selectedId: _tab,
        idOf: (t) => t.id,
        labelOf: (t) => t.label,
        iconOf: (t) => t.icon,
        onSelected: (id) => setState(() => _tab = id),
      ),
    );
  }

  List<Widget> _tabBody(StudioApi api) {
    final Widget w;
    switch (_tab) {
      case 'voices':
        w = _buildVoices(api);
      case 'music':
        w = _buildMusic(api);
      case 'sounds':
        w = _buildSounds(api);
      case 'convert':
        w = _buildConvert(api);
      case 'edit':
        w = _buildEdit(api);
      case 'clean':
        w = _buildClean(api);
      case 'transcribe':
        w = _buildTranscribe(api);
      case 'train':
        w = _buildTrain();
      default:
        w = _buildSpeech(api);
    }
    return [w];
  }

  Widget _nowPlayingBar() {
    final durMs = _dur.inMilliseconds > 0 ? _dur.inMilliseconds : 1;
    final posMs = _pos.inMilliseconds.clamp(0, durMs);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 8,
      color: scheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              IconButton.filledTonal(
                icon: _nowLoading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                tooltip: _playing ? 'Pause' : 'Play',
                onPressed: _nowLoading
                    ? null
                    : () async {
                        if (_playing) {
                          await _player.pause();
                        } else {
                          await _player.resume();
                        }
                      },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _nowTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    Row(
                      children: [
                        Text(_fmtDur(_pos), style: _kHint),
                        Expanded(
                          child: Slider(
                            value: posMs.toDouble(),
                            min: 0,
                            max: durMs.toDouble(),
                            onChanged: _dur > Duration.zero
                                ? (v) => setState(() => _pos = Duration(milliseconds: v.round()))
                                : null,
                            onChangeEnd: _dur > Duration.zero ? (v) => _player.seek(Duration(milliseconds: v.round())) : null,
                          ),
                        ),
                        Text(_fmtDur(_dur), style: _kHint),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.stop_rounded),
                tooltip: 'Stop',
                onPressed: _stopPlayback,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorCard(String? error, {VoidCallback? onRetry}) {
    if (error == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(top: 10), child: ErrorBox(error, onRetry: onRetry));
  }

  // ---- Speech ---------------------------------------------------------------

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
        PromptAssistStrip(
          controller: _speechText,
          kind: 'audio',
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 12),
        const Text('Voice', style: _kLabel),
        const SizedBox(height: 6),
        if (_voices.isEmpty)
          Text(
            'No saved voices — the server default voice will be used.',
            style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.55)),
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
        const Text('Format', style: _kLabel),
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
        _sliderRow('Speed ×${_speed.toStringAsFixed(2)}', _speed, 0.5, 2.0, 15, (v) => setState(() => _speed = v)),
        TextField(
          controller: _speechLang,
          decoration: const InputDecoration(
            hintText: 'Language (optional, e.g. en)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: _speechBusy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.graphic_eq_rounded),
            label: Text(_speechBusy ? 'Generating speech…' : 'Speak'),
            onPressed: _speechBusy || _speechText.text.trim().isEmpty ? null : _speak,
          ),
        ),
        _errorCard(_speechError, onRetry: _speak),
        if (_lastBytes != null || _lastUrl != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton.tonalIcon(
                icon: Icon(_nowKey == 'speech' && _playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                label: Text(_nowKey == 'speech' && _playing ? 'Pause' : 'Play'),
                onPressed: _playSpeechAgain,
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.stop_rounded),
                label: const Text('Stop'),
                onPressed: _stopPlayback,
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Save'),
                onPressed: () {
                  if (_lastBytes != null) {
                    saveMediaBytesDirect(
                      context,
                      bytes: _lastBytes!,
                      fileName: 'speech.$_lastFormat',
                      mimeType: audioMimeForExt(_lastFormat),
                    );
                  } else if (_lastUrl != null) {
                    saveMediaBytes(
                      context,
                      api,
                      url: _lastUrl!,
                      fileName: 'speech.$_lastFormat',
                      mimeType: audioMimeForExt(_lastFormat),
                    );
                  }
                },
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _sliderRow(String label, double value, double min, double max, int? divisions, ValueChanged<double> onChanged) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _kLabel,
          ),
        ),
        Expanded(
          flex: 3,
          child: Slider(value: value, min: min, max: max, divisions: divisions, onChanged: onChanged),
        ),
      ],
    );
  }

  // ---- Voices ---------------------------------------------------------------

  Widget _buildVoices(StudioApi api) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        if (_voices.isEmpty)
          Text(
            'No saved voices yet. Save one from a clip below to use it in Speech and Change voice.',
            style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.6)),
          )
        else
          for (final v in _voices) _voiceRow(api, v),
        const SizedBox(height: 14),
        const SectionHeader('Save a voice from a clip'),
        TextField(
          controller: _voiceName,
          decoration: const InputDecoration(labelText: 'Voice name', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _voiceTranscript,
          minLines: 1,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Transcript of the clip (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_voiceInputId != null)
              InputChip(
                label: Text(_voiceInputName ?? 'Uploaded clip', overflow: TextOverflow.ellipsis),
                onDeleted: () => setState(() {
                  _voiceInputId = null;
                  _voiceInputName = null;
                }),
              )
            else
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(_uploadBusy ? 'Uploading…' : 'Pick a reference clip'),
                onPressed: _uploadBusy
                    ? null
                    : () => _uploadFor((id, name) => setState(() {
                          _voiceInputId = id;
                          _voiceInputName = name;
                        })),
              ),
          ],
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.save_rounded),
          label: const Text('Save voice'),
          onPressed: _voiceBusy ? null : _createVoice,
        ),
        if (_voiceBusy) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Saving voice…', style: _kHint)),
        _errorCard(_voiceError),
      ],
    );
  }

  Widget _voiceRow(StudioApi api, Map<String, dynamic> v) {
    final id = (v['id'] ?? v['voice_id'] ?? v['name'] ?? '').toString();
    final name = (v['name'] ?? v['label'] ?? id).toString();
    final dur = v['duration_s'];
    final key = 'voice:$id';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: StudioCard(
        child: Row(
          children: [
            IconButton(
              icon: Icon(_nowKey == key && _playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              tooltip: _nowKey == key && _playing ? 'Pause' : 'Play',
              onPressed: id.isEmpty
                  ? null
                  : () => _toggleClip(key, name, () => _playUrl(api, api.mediaUrl('/api/inference/audio/voices/$id/file'))),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  if (dur is num)
                    Text('${dur.toStringAsFixed(1)}s', style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.55))),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: 'Delete voice',
              onPressed: id.isEmpty ? null : () => _deleteVoice(id, name),
            ),
          ],
        ),
      ),
    );
  }

  // ---- Music ----------------------------------------------------------------

  Widget _buildMusic(StudioApi api) {
    final models = _modelsFor('music');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        TextField(
          controller: _musicPrompt,
          minLines: 2,
          maxLines: 5,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Describe the song — style, mood, instruments, subject…',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _musicLyrics,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: 'Lyrics (optional — the model writes them if left empty)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Instrumental', style: _kLabel),
          value: _musicInstrumental,
          onChanged: (v) => setState(() => _musicInstrumental = v),
        ),
        _sliderRow('Length ${_musicDur.toStringAsFixed(0)}s', _musicDur, 5, 240, 47, (v) => setState(() => _musicDur = v)),
        _sliderRow('Take ${_musicVars}x', _musicVars.toDouble(), 1, 4, 3, (v) => setState(() => _musicVars = v.round())),
        if (models.isNotEmpty) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: models.any((m) => m['id'].toString() == _musicModel) ? _musicModel : null,
            decoration: const InputDecoration(labelText: 'Music model', border: OutlineInputBorder()),
            items: [
              for (final m in models)
                DropdownMenuItem(
                  value: m['id'].toString(),
                  child: Text((m['display_name'] ?? m['id']).toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() => _musicModel = v),
          ),
        ],
        const SizedBox(height: 14),
        _runButtons(
          label: 'Generate song',
          icon: Icons.music_note_rounded,
          onRun: _musicPrompt.text.trim().isEmpty || _runBusy
              ? null
              : () => _run({
                    'workflow': 'music',
                    'mode': 'song',
                    'text': _musicPrompt.text.trim(),
                    if (_musicLyrics.text.trim().isNotEmpty) 'lyrics': _musicLyrics.text.trim(),
                    'instrumental': _musicInstrumental,
                    'duration_s': _musicDur,
                    'variations': _musicVars,
                    if (_musicModel != null) 'model': _musicModel,
                  }, title: _musicPrompt.text.trim()),
        ),
        _runStatus(),
      ],
    );
  }

  // ---- Sounds ---------------------------------------------------------------

  Widget _buildSounds(StudioApi api) {
    final models = _modelsFor('music');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        TextField(
          controller: _sfxPrompt,
          minLines: 2,
          maxLines: 4,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Describe the sound — e.g. "heavy rain on a tin roof"',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        _sliderRow('Length ${_sfxDur.toStringAsFixed(0)}s', _sfxDur, 1, 60, 59, (v) => setState(() => _sfxDur = v)),
        if (models.isNotEmpty) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: models.any((m) => m['id'].toString() == _musicModel) ? _musicModel : null,
            decoration: const InputDecoration(labelText: 'Model', border: OutlineInputBorder()),
            items: [
              for (final m in models)
                DropdownMenuItem(
                  value: m['id'].toString(),
                  child: Text((m['display_name'] ?? m['id']).toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() => _musicModel = v),
          ),
        ],
        const SizedBox(height: 14),
        _runButtons(
          label: 'Make sound',
          icon: Icons.volume_up_rounded,
          onRun: _sfxPrompt.text.trim().isEmpty || _runBusy
              ? null
              : () => _run({
                    'workflow': 'music',
                    'mode': 'sfx',
                    'text': _sfxPrompt.text.trim(),
                    'duration_s': _sfxDur,
                    if (_musicModel != null) 'model': _musicModel,
                  }, title: _sfxPrompt.text.trim()),
        ),
        _runStatus(),
      ],
    );
  }

  // ---- Change voice ---------------------------------------------------------

  Widget _buildConvert(StudioApi api) {
    final targetOk = _convVoiceId != null && _convVoiceId!.isNotEmpty;
    final sourceOk = _convClipId != null || _convInputId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        const Text('Source audio', style: _kLabel),
        const SizedBox(height: 6),
        _sourcePicker(
          clipId: _convClipId,
          inputId: _convInputId,
          inputName: _convInputName,
          onChanged: (clip, input, name) => setState(() {
            _convClipId = clip;
            _convInputId = input;
            _convInputName = name;
          }),
        ),
        const SizedBox(height: 14),
        const Text('Target voice', style: _kLabel),
        const SizedBox(height: 6),
        if (_voices.isEmpty)
          Text(
            'No saved voices — add one in the Voices tab first.',
            style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.6)),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final v in _voices)
                ChoiceChip(
                  label: Text((v['name'] ?? v['id'] ?? 'Voice').toString()),
                  selected: _convVoiceId == v['id']?.toString(),
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _convVoiceId = v['id']?.toString()),
                ),
            ],
          ),
        const SizedBox(height: 10),
        const Text('Style', style: _kLabel),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(label: const Text('Speech'), selected: _convMode == 'speech', showCheckmark: false, onSelected: (_) => setState(() => _convMode = 'speech')),
            ChoiceChip(label: const Text('Singing'), selected: _convMode == 'singing', showCheckmark: false, onSelected: (_) => setState(() => _convMode = 'singing')),
            ChoiceChip(label: const Text('Keep source style'), selected: _convStyle == 'source', showCheckmark: false, onSelected: (_) => setState(() => _convStyle = 'source')),
            ChoiceChip(label: const Text('Target style'), selected: _convStyle == 'target', showCheckmark: false, onSelected: (_) => setState(() => _convStyle = 'target')),
          ],
        ),
        _sliderRow('Pitch ${_convPitch >= 0 ? '+' : ''}${_convPitch.toStringAsFixed(0)}', _convPitch, -12, 12, 24, (v) => setState(() => _convPitch = v)),
        const SizedBox(height: 6),
        _runButtons(
          label: 'Change voice',
          icon: Icons.swap_horiz_rounded,
          onRun: !sourceOk || !targetOk || _runBusy
              ? null
              : () => _run({
                    'workflow': 'convert',
                    'inputs': {
                      'source': {
                        if (_convClipId != null) 'clip_id': _convClipId,
                        if (_convInputId != null) 'input_id': _convInputId,
                      },
                      'target': {'voice_id': _convVoiceId},
                    },
                    'convert': {
                      'mode': _convMode,
                      'style': _convStyle,
                      if (_convPitch != 0) 'pitch': _convPitch.round(),
                    },
                  }, title: 'Voice change'),
        ),
        _runStatus(),
      ],
    );
  }

  // ---- Edit words -----------------------------------------------------------

  Widget _buildEdit(StudioApi api) {
    final sourceOk = _editClipId != null || _editInputId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        const Text('Clip to edit', style: _kLabel),
        const SizedBox(height: 6),
        _sourcePicker(
          clipId: _editClipId,
          inputId: _editInputId,
          inputName: _editInputName,
          onChanged: (clip, input, name) => setState(() {
            _editClipId = clip;
            _editInputId = input;
            _editInputName = name;
          }),
        ),
        const SizedBox(height: 14),
        const Text('New words', style: _kLabel),
        const SizedBox(height: 6),
        TextField(
          controller: _editText,
          minLines: 3,
          maxLines: 8,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Type the corrected text the clip should say',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        _runButtons(
          label: 'Apply edit',
          icon: Icons.edit_rounded,
          onRun: !sourceOk || _editText.text.trim().isEmpty || _runBusy
              ? null
              : () => _run({
                    'workflow': 'edit',
                    'text': _editText.text.trim(),
                    'edit': {'mode': 'words'},
                    'inputs': {
                      'source': {
                        if (_editClipId != null) 'clip_id': _editClipId,
                        if (_editInputId != null) 'input_id': _editInputId,
                      },
                    },
                  }, title: 'Edited clip'),
        ),
        _runStatus(),
      ],
    );
  }

  // ---- Clean & split --------------------------------------------------------

  Widget _buildClean(StudioApi api) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        const Text('Clip', style: _kLabel),
        const SizedBox(height: 6),
        if (_gallery.isEmpty)
          Text(
            'No clips on the server yet — generate one first.',
            style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.6)),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in _gallery.take(8))
                ChoiceChip(
                  label: Text(_clipLabel(c), overflow: TextOverflow.ellipsis),
                  selected: _cleanClipId == c['id'].toString(),
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _cleanClipId = c['id'].toString()),
                ),
            ],
          ),
        const SizedBox(height: 14),
        const Text('Trim & fade', style: _kLabel),
        _sliderRow('Start ${_trimStart.toStringAsFixed(1)}s', _trimStart, 0, 120, 120, (v) => setState(() => _trimStart = v)),
        _sliderRow('End ${_trimEnd.toStringAsFixed(0)}s (0 = end)', _trimEnd, 0, 240, 240, (v) => setState(() => _trimEnd = v)),
        _sliderRow('Fade in ${_fadeIn.toStringAsFixed(1)}s', _fadeIn, 0, 10, 20, (v) => setState(() => _fadeIn = v)),
        _sliderRow('Fade out ${_fadeOut.toStringAsFixed(1)}s', _fadeOut, 0, 10, 20, (v) => setState(() => _fadeOut = v)),
        const SizedBox(height: 8),
        const Text('Effect', style: _kLabel),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(label: const Text('None'), selected: _effect == null, showCheckmark: false, onSelected: (_) => setState(() => _effect = null)),
            for (final e in const ['phone', 'radio', 'room', 'hall', 'far', 'warm'])
              ChoiceChip(label: Text(e), selected: _effect == e, showCheckmark: false, onSelected: (_) => setState(() => _effect = e)),
          ],
        ),
        if (_effect != null) _sliderRow('Amount ${(_effectAmount * 100).toStringAsFixed(0)}%', _effectAmount, 0, 1, 10, (v) => setState(() => _effectAmount = v)),
        const SizedBox(height: 8),
        const Text('Background', style: _kLabel),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(label: const Text('None'), selected: _background == null, showCheckmark: false, onSelected: (_) => setState(() => _background = null)),
            for (final b in const ['rain', 'cafe', 'hum'])
              ChoiceChip(label: Text(b), selected: _background == b, showCheckmark: false, onSelected: (_) => setState(() => _background = b)),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.auto_fix_high_rounded),
              label: Text(_cleanBusy ? 'Cleaning…' : 'Clean & save copy'),
              onPressed: _cleanClipId == null || _cleanBusy ? null : _processClip,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.call_split_rounded),
              label: const Text('Split stems'),
              onPressed: _cleanClipId == null || _runBusy ? null : _separateStems,
            ),
          ],
        ),
        _errorCard(_cleanError, onRetry: _processClip),
        _runStatus(),
      ],
    );
  }

  // ---- Transcribe -----------------------------------------------------------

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
            style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.6)),
          ),
        ],
        if (downloaded.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            'Downloaded: ${downloaded.join(', ')}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.6)),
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
        if (_transBusy) const Padding(padding: EdgeInsets.only(top: 10), child: Text('Transcribing… the model may download on first use.', style: _kHint)),
        _errorCard(_transError, onRetry: _transcribe),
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

  // ---- Train ----------------------------------------------------------------

  Widget _buildTrain() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: 14),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Audio training', style: _kLabel),
              SizedBox(height: 6),
              Text(
                'Studio trains speech and audio models from the Train tab: pick an audio training recipe and your dataset there. '
                'This Audio page covers inference — speech, voices, music, sounds, voice change, word edits, cleanup, stem splitting and transcription.',
                style: _kHint,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---- Shared widgets -------------------------------------------------------

  Widget _sourcePicker({
    required String? clipId,
    required String? inputId,
    required String? inputName,
    required void Function(String? clip, String? input, String? name) onChanged,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final c in _gallery.take(6))
          ChoiceChip(
            label: Text(_clipLabel(c), overflow: TextOverflow.ellipsis),
            selected: clipId == c['id'].toString(),
            showCheckmark: false,
            onSelected: (_) => onChanged(c['id'].toString(), null, null),
          ),
        if (inputId != null)
          InputChip(
            label: Text(inputName ?? 'Uploaded clip', overflow: TextOverflow.ellipsis),
            onDeleted: () => onChanged(null, null, null),
          ),
        ActionChip(
          avatar: const Icon(Icons.upload_file_rounded, size: 16),
          label: Text(_uploadBusy ? 'Uploading…' : 'Upload file'),
          onPressed: _uploadBusy ? null : () => _uploadFor((id, name) => onChanged(null, id, name)),
        ),
      ],
    );
  }

  Widget _runButtons({required String label, required IconData icon, required VoidCallback? onRun}) {
    return Row(
      children: [
        FilledButton.icon(icon: Icon(icon), label: Text(label), onPressed: onRun),
        if (_runBusy) ...[
          const SizedBox(width: 12),
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 8),
          const Text('Running…', style: _kHint),
        ],
      ],
    );
  }

  Widget _cancelRow() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text('Cancel run'),
            onPressed: _cancelRun,
          ),
        ],
      ),
    );
  }

  Widget _runStatus() {
    if (!_runBusy && _runError == null && _runWarnings.isEmpty && _runNote == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_runBusy && _runCancelId != null) _cancelRow(),
        if (_runError != null) _errorCard(_runError),
        if (_runWarnings.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: StudioCard(
              child: Text(
                _runWarnings.join('\n'),
                style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.75)),
              ),
            ),
          ),
        if (_runNote != null && _runNote!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_runNote!, style: _kHint.copyWith(color: context.colors.onSurface.withValues(alpha: 0.6))),
          ),
      ],
    );
  }

  Widget _buildGalleryRow(StudioApi api, Map<String, dynamic> item) {
    final id = (item['id'] ?? '').toString();
    final url = (item['url'] ?? '').toString();
    final prompt = (item['prompt'] ?? '').toString();
    final model = (item['model'] ?? '').toString();
    final dur = item['duration_s'];
    final wf = (item['workflow'] ?? '').toString();
    final key = 'clip:$id';
    final meta = [
      if (dur is num) '${dur.toStringAsFixed(1)}s',
      if (wf.isNotEmpty) wf,
      if (model.isNotEmpty) model,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: StudioCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconButton(
              icon: Icon(_nowKey == key && _playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              tooltip: _nowKey == key && _playing ? 'Pause' : 'Play',
              onPressed: url.isEmpty ? null : () => _playGalleryItem(api, item),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    prompt.isEmpty ? (wf.isEmpty ? '(no prompt)' : wf) : prompt,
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
                icon: const Icon(Icons.download_rounded, size: 20),
                tooltip: 'Save file',
                onPressed: url.isEmpty
                    ? null
                    : () => saveMediaBytes(
                          context,
                          api,
                          url: url,
                          fileName: '$id.mp3',
                          mimeType: 'audio/mpeg',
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
      if (_nowKey == 'clip:$id') await _stopPlayback();
      await _reloadGallery();
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : '$e');
    }
  }
}
