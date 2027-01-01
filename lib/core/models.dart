import 'dart:convert';

int? _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

double? _asDouble(dynamic v) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

String _asString(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  if (v is String) return v;
  return v.toString();
}

/// A Studio server the user has paired with.
class ServerConfig {
  final String id;
  String name;
  String url;
  String token;
  /// Studio session refresh token (password sign-in only). Kept in secure
  /// storage alongside [token], never in the plain server list.
  String refreshToken;
  String authKind; // 'key' | 'password'
  String username;
  DateTime lastSeen;
  String version;

  ServerConfig({
    required this.id,
    required this.name,
    required this.url,
    this.token = '',
    this.refreshToken = '',
    this.authKind = 'key',
    this.username = '',
    DateTime? lastSeen,
    this.version = '',
  }) : lastSeen = lastSeen ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'authKind': authKind,
        'username': username,
        'lastSeen': lastSeen.millisecondsSinceEpoch,
        'version': version,
      };

  factory ServerConfig.fromJson(Map<String, dynamic> j) => ServerConfig(
        id: _asString(j['id']),
        name: _asString(j['name'], 'Unsloth Studio'),
        url: _asString(j['url']),
        authKind: _asString(j['authKind'], 'key'),
        username: _asString(j['username']),
        lastSeen: DateTime.fromMillisecondsSinceEpoch(_asInt(j['lastSeen']) ?? 0),
        version: _asString(j['version']),
      );
}

class ChatThread {
  final String id;
  String title;
  String modelId;
  String modelType;
  bool archived;
  int createdAt;
  int updatedAt;
  int messageCount;

  ChatThread({
    required this.id,
    required this.title,
    required this.modelId,
    this.modelType = 'base',
    this.archived = false,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.messageCount = 0,
  });

  factory ChatThread.fromJson(Map<String, dynamic> j) => ChatThread(
        id: _asString(j['id']),
        title: _asString(j['title'], 'New Chat'),
        modelId: _asString(j['modelId']),
        modelType: _asString(j['modelType'], 'base'),
        archived: j['archived'] == true,
        createdAt: _asInt(j['createdAt']) ?? 0,
        updatedAt: _asInt(j['updatedAt']) ?? _asInt(j['modifiedAt']) ?? _asInt(j['createdAt']) ?? 0,
        messageCount: _asInt(j['messageCount']) ?? _asInt(j['message_count']) ?? 0,
      );

  DateTime get updatedAtDate => DateTime.fromMillisecondsSinceEpoch(updatedAt);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'modelId': modelId,
        'modelType': modelType,
        'archived': archived,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'messageCount': messageCount,
      };
}

/// A piece of a message body: reasoning or visible text.
class ChatPart {
  final String type;
  String text;
  final String? name;
  final String? mime;
  final String? format;
  int? sizeBytes;
  ChatPart(this.type, this.text, {this.name, this.mime, this.format, this.sizeBytes});

  /// A file/media attachment carried by the message (photo, video, audio clip
  /// or document), as opposed to visible caret text.
  bool get isMedia => type == 'image_url' || type == 'video_url' || type == 'audio' || type == 'document';
}

class ChatMessage {
  final String id;
  final String role;
  final List<ChatPart> parts;
  final DateTime createdAt;
  bool streaming;

  /// Tool activity for this turn: {name, args, result, running}.
  final List<Map<String, dynamic>> tools = [];

  /// Transient status line streamed by Studio (`tool_status`), e.g.
  /// "Searching: Huber Heights weather".
  String? statusText;

  /// Output speed for this reply in tokens per second, measured when the run
  /// finished (from Studio's usage chunk or a character estimate).
  double? tokS;

  /// Completion tokens reported by Studio's usage chunk, when it sent one.
  int? outTokens;

  /// Studio chat attachments attached to this message (preserved across syncs).
  final List<Map<String, dynamic>> attachments;

  ChatMessage({
    required this.id,
    required this.role,
    required this.parts,
    DateTime? createdAt,
    this.streaming = false,
    List<Map<String, dynamic>>? attachments,
  })  : createdAt = createdAt ?? DateTime.now(),
        attachments = attachments ?? [];

  String get text => parts.where((p) => p.type == 'text').map((p) => p.text).join();
  String get reasoning => parts.where((p) => p.type == 'reasoning').map((p) => p.text).join();
  bool get isUser => role == 'user';
  bool get isAssistant => role == 'assistant';

  /// Media/document parts attached to this message (photos, video, audio, docs).
  List<ChatPart> get mediaParts => parts.where((p) => p.isMedia).toList();
  bool get hasMedia => parts.any((p) => p.isMedia);

  static String? _imageUrlFromPart(Map item) {
    final raw = item['image_url'] ?? item['image'] ?? item['url'] ?? item['input_image'];
    if (raw is String && (raw.startsWith('data:') || raw.startsWith('http://') || raw.startsWith('https://'))) {
      return raw;
    }
    if (raw is Map) {
      final u = raw['url'] ?? raw['data'];
      if (u is String) {
        if (u.isEmpty) return u;
        return u.startsWith('data:') || u.startsWith('http') ? u : 'data:image/png;base64,$u';
      }
    }
    final t = item['text'];
    if (t is String && (t.startsWith('data:image/') || t.startsWith('https://') || t.startsWith('http://'))) {
      return t;
    }
    return null;
  }

  static String _partName(Map item) {
    final n = item['name'] ?? item['filename'];
    if (n is String && n.isNotEmpty) return n;
    final sub = item['image_url'] ?? item['video_url'] ?? item['input_document'] ?? item['document'];
    if (sub is Map) {
      final f = sub['filename'] ?? sub['name'];
      if (f is String && f.isNotEmpty) return f;
    }
    return '';
  }

  static String? _partMime(Map item, Map parent) {
    for (final k in const ['mime', 'mimeType', 'media_type', 'contentType']) {
      final v = item[k] ?? parent[k];
      if (v is String && v.isNotEmpty) return v;
    }
    final sub = item['input_document'] ?? item['document'];
    if (sub is Map) {
      final m = sub['media_type'] ?? sub['mime'] ?? sub['mimeType'];
      if (m is String && m.isNotEmpty) return m;
    }
    return null;
  }

  static String? _mimeFromDataUrl(String url) {
    if (!url.startsWith('data:')) return null;
    final semi = url.indexOf(';');
    if (semi <= 5) return null;
    return url.substring(5, semi).toLowerCase();
  }

  static String? _videoUrlFromPart(Map item) {
    final raw = item['video_url'] ?? item['video'] ?? item['input_video'];
    if (raw is String && raw.isNotEmpty) return raw;
    if (raw is Map) {
      final u = raw['url'] ?? raw['data'];
      if (u is String && u.isNotEmpty) return u;
    }
    final t = item['text'];
    if (t is String && t.isNotEmpty && (t.startsWith('data:video/') || t.startsWith('http'))) return t;
    return null;
  }

  static String _audioFormatFromMime(String? mime) {
    final m = (mime ?? '').toLowerCase();
    if (m.contains('mp4') || m.contains('m4a')) return 'm4a';
    if (m.contains('mpeg') || m.contains('mp3')) return 'mp3';
    if (m.contains('wav') || m.contains('wave')) return 'wav';
    if (m.contains('flac')) return 'flac';
    if (m.contains('ogg') || m.contains('opus')) return 'ogg';
    if (m.contains('webm')) return 'webm';
    return 'wav';
  }

  static List<ChatPart> _partsFromList(List items) {
    final parts = <ChatPart>[];
    for (final item in items) {
      if (item is Map) {
        final type = _asString(item['type'], 'text');
        if (type == 'text') {
          parts.add(ChatPart('text', _asString(item['text'] ?? item['content'])));
        } else if (type == 'reasoning' || type == 'thinking') {
          parts.add(ChatPart('reasoning', _asString(item['text'] ?? item['thinking'])));
        } else if (type == 'image' || type == 'image_url' || type == 'input_image') {
          final url = _imageUrlFromPart(item);
          parts.add(url != null
              ? ChatPart('image_url', url,
                  name: _partName(item), mime: _partMime(item, item) ?? _mimeFromDataUrl(url))
              : ChatPart('image', '[image]'));
        } else if (type == 'video_url' || type == 'input_video' || type == 'video') {
          final url = _videoUrlFromPart(item);
          parts.add(url != null
              ? ChatPart('video_url', url,
                  name: _partName(item), mime: _partMime(item, item) ?? _mimeFromDataUrl(url) ?? 'video/mp4')
              : ChatPart('video_url', '', name: _partName(item), mime: _partMime(item, item) ?? 'video/mp4'));
        } else if (type == 'input_audio' || type == 'audio') {
          final raw = item['input_audio'] ?? item['audio'];
          String? data;
          String? fmt = _asString(item['format']);
          if (raw is Map) {
            data = _asString(raw['data']);
            if (fmt.isEmpty) fmt = _asString(raw['format']);
          } else if (raw is String) {
            data = raw;
          }
          if (data == null || data.isEmpty) {
            // Local archive shape: payload kept in `text`.
            final t = item['text'];
            if (t is String && t.isNotEmpty) data = t;
          }
          if (data != null && data.isNotEmpty) {
            var mime = _partMime(item, item);
            if (data.startsWith('data:')) {
              mime ??= _mimeFromDataUrl(data);
              final comma = data.indexOf(',');
              if (comma > 0) data = data.substring(comma + 1);
            }
            parts.add(ChatPart('audio', data,
                name: _partName(item),
                mime: mime,
                format: fmt.isEmpty ? _audioFormatFromMime(mime) : fmt));
          }
        } else if (type == 'input_document' || type == 'document' || type == 'file') {
          final d = item['input_document'] ?? item['document'] ?? item['file'];
          String data = '';
          String? mime;
          String filename = '';
          if (d is Map) {
            data = _asString(d['file_data'] ?? d['data'] ?? d['content']);
            if (data.isEmpty) data = _asString(d['text']);
            filename = _asString(d['filename'] ?? d['name']);
            mime = _asString(d['media_type'] ?? d['mime'] ?? d['mimeType'] ?? d['contentType']);
          } else if (d is String) {
            data = d;
          }
          if (data.isEmpty) data = _asString(item['text']);
          if (data.isEmpty) continue;
          final localMime = _partMime(item, item);
          final m = (mime != null && mime.isNotEmpty) ? mime : (localMime ?? _mimeFromDataUrl(data) ?? 'application/octet-stream');
          final localName = _partName(item);
          parts.add(ChatPart('document', data,
              name: (filename.isNotEmpty ? filename : localName).isEmpty ? null : (filename.isNotEmpty ? filename : localName),
              mime: m));
        }
      } else if (item != null) {
        parts.add(ChatPart('text', item.toString()));
      }
    }
    return parts;
  }

  static List<ChatPart> parseContent(dynamic content) {
    if (content == null) return [];
    if (content is String) {
      final t = content.trim();
      if (t.startsWith('[') && t.endsWith(']')) {
        try {
          final decoded = jsonDecode(t);
          if (decoded is List && decoded.any((e) => e is Map)) {
            final parts = _partsFromList(decoded);
            if (parts.isNotEmpty) return parts;
          }
        } catch (_) {
          // fall through to plain text
        }
      }
      return [ChatPart('text', content)];
    }
    if (content is List) {
      if (!content.any((e) => e is Map)) return [ChatPart('text', content.toString())];
      return _partsFromList(content);
    }
    return [ChatPart('text', content.toString())];
  }

  factory ChatMessage.fromJson(Map<String, dynamic> j) {
    final m = ChatMessage(
      id: _asString(j['id']),
      role: _asString(j['role'], 'assistant'),
      parts: parseContent(j['content']),
      createdAt: DateTime.fromMillisecondsSinceEpoch(_asInt(j['createdAt']) ?? DateTime.now().millisecondsSinceEpoch),
    );
    var att = j['attachments'];
    if (att is String) {
      try {
        att = jsonDecode(att);
      } catch (_) {
        att = null;
      }
    }
    if (att is List) {
      for (final a in att) {
        if (a is Map) m.attachments.add(Map<String, dynamic>.from(a));
      }
    }
    return m;
  }

  /// Local archive shape (keeps tool cards too, which the Studio sync drops).
  Map<String, dynamic> toLocalJson() => {
        'id': id,
        'role': role,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'content': [for (final p in parts) _partToLocal(p)],
        'tools': tools,
        if (attachments.isNotEmpty) 'attachments': [for (final a in attachments) _localAttachment(a)],
        if (statusText != null) 'statusText': statusText,
        if (tokS != null) 'tokS': tokS,
        if (outTokens != null) 'outTokens': outTokens,
      };

  factory ChatMessage.fromLocalJson(Map<String, dynamic> j) {
    final m = ChatMessage(
      id: _asString(j['id']),
      role: _asString(j['role'], 'assistant'),
      parts: parseContent(j['content']),
      createdAt: DateTime.fromMillisecondsSinceEpoch(_asInt(j['createdAt']) ?? DateTime.now().millisecondsSinceEpoch),
    );
    if (j['attachments'] is List) {
      for (final a in j['attachments'] as List) {
        if (a is Map) m.attachments.add(Map<String, dynamic>.from(a));
      }
    }
    if (j['tools'] is List) {
      for (final t in j['tools'] as List) {
        if (t is Map) m.tools.add(Map<String, dynamic>.from(t));
      }
    }
    m.statusText = j['statusText'] is String ? j['statusText'] as String : null;
    if (j['tokS'] is num) m.tokS = (j['tokS'] as num).toDouble();
    if (j['outTokens'] is num) m.outTokens = (j['outTokens'] as num).toInt();
    return m;
  }

  static Map<String, dynamic> _partToLocal(ChatPart p) {
    final payload = p.isMedia ? _localPayload(p) : p.text;
    return {
      'type': p.type,
      'text': payload,
      if (p.name != null && p.name!.isNotEmpty) 'name': p.name,
      if (p.mime != null && p.mime!.isNotEmpty) 'mime': p.mime,
      if (p.format != null && p.format!.isNotEmpty) 'format': p.format,
      if (p.type == 'image_url') 'image_url': {'url': payload},
    };
  }

  static String _localPayload(ChatPart p) {
    if (p.type == 'audio') return p.text.length > 250000 ? '' : p.text;
    if (p.type == 'document' && !p.text.startsWith('data:')) {
      return p.text.length > 250000 ? '' : p.text;
    }
    return _localImageValue(p.text);
  }

  static Map<String, dynamic> _localAttachment(Map<String, dynamic> a) => {
        for (final e in a.entries)
          if (e.key != 'content') e.key: e.value,
      };

  /// Keeps SharedPreferences payloads bounded: multi-megabyte inline data URLs
  /// are re-fetched from the server on demand instead of bloating local prefs.
  static String _localImageValue(String url) =>
      url.startsWith('data:') && url.length > 250000 ? '' : url;

  /// Public wrapper around the per-part payload builder.
  static List<Map<String, dynamic>> inferencePartsFor(ChatPart p) => _inferencePartsFor(p);

  /// One multimodal content part for a media part, or null when the payload
  /// is a placeholder (blanked in the local archive).
  static List<Map<String, dynamic>> _inferencePartsFor(ChatPart p) {
    if (p.text.isEmpty) return const [];
    switch (p.type) {
      case 'image_url':
        return [
          {'type': 'image_url', 'image_url': {'url': p.text}}
        ];
      case 'video_url':
        return [
          {'type': 'video_url', 'video_url': {'url': p.text}}
        ];
      case 'audio':
        return [
          {
            'type': 'input_audio',
            'input_audio': {
              'data': p.text,
              if (p.format != null && p.format!.isNotEmpty) 'format': p.format,
            },
            'studio_replay': true,
          }
        ];
      case 'document':
        final mime = p.mime ?? 'application/octet-stream';
        if (mime.startsWith('text/') && !p.text.startsWith('data:')) {
          // Text-like files are inlined so text-only local models can read them.
          return [
            {'type': 'text', 'text': '[Attached file: ${p.name ?? 'file'}]\n${p.text}'}
          ];
        }
        return [
          {
            'type': 'input_document',
            'input_document': {
              'file_data': p.text,
              'filename': p.name ?? 'document',
              'media_type': mime,
            }
          }
        ];
      default:
        return const [];
    }
  }

  /// Content payload for `/api/inference/chat/completions`. Plain string when
  /// there is no media; multimodal content parts when photos, video, audio or
  /// documents are attached.
  dynamic inferenceContent() {
    final media = mediaParts.where((p) => p.text.isNotEmpty).toList();
    final txt = text.trim();
    if (media.isEmpty) return txt;
    final out = <Map<String, dynamic>>[];
    if (txt.isNotEmpty) out.add({'type': 'text', 'text': txt});
    for (final p in media) {
      out.addAll(_inferencePartsFor(p));
    }
    if (out.length == 1 && txt.isNotEmpty) return txt;
    return out;
  }

  List<Map<String, dynamic>> toApiMessageList() => [
        {
          'role': role,
          'content': inferenceContent(),
        }
      ];

  /// Content parts as the Studio sync endpoint stores them.
  List<Map<String, dynamic>> syncContentParts() {
    final out = <Map<String, dynamic>>[];
    for (final p in parts) {
      if (p.isMedia) {
        out.addAll(_inferencePartsFor(p));
      } else {
        out.add({'type': p.type, 'text': p.text});
      }
    }
    return out;
  }

  /// The content shape the Studio "sync messages" endpoint expects.
  Map<String, dynamic> toSyncJson(String threadId) => {
        'id': id,
        'threadId': threadId,
        'parentId': null,
        'role': role,
        'content': jsonEncode(syncContentParts()),
        'attachments': attachments.isEmpty ? null : attachments,
        'metadata': <String, dynamic>{},
        'createdAt': createdAt.millisecondsSinceEpoch,
      };
}

/// An installed / selectable model from /api/models/list.
class ModelInfo {
  final String id;
  final String name;
  final bool isVision;
  final bool isEmbedding;
  final bool isLora;
  final bool isGguf;
  final bool isMlx;
  final bool isAudio;
  final String baseModel;
  final bool loaded;
  final String quant;
  final int? contextLength;
  final Map<String, dynamic> capabilities;

  ModelInfo({
    required this.id,
    required this.name,
    this.isVision = false,
    this.isEmbedding = false,
    this.isLora = false,
    this.isGguf = false,
    this.isMlx = false,
    this.isAudio = false,
    this.baseModel = '',
    this.loaded = false,
    this.quant = '',
    this.contextLength,
    this.capabilities = const {},
  });

  factory ModelInfo.fromJson(Map<String, dynamic> j) => ModelInfo(
        id: _asString(j['id']),
        name: _asString(j['name'], _asString(j['display_name'], _asString(j['id']))),
        isVision: j['is_vision'] == true || (j['capabilities'] is Map && j['capabilities']['vision'] == true),
        isEmbedding: j['is_embedding'] == true,
        isLora: j['is_lora'] == true || _asString(j['id']).toLowerCase().contains('lora'),
        isGguf: j['is_gguf'] == true || _asString(j['id']).toUpperCase().contains('GGUF'),
        isMlx: j['is_mlx'] == true || _asString(j['id']).toUpperCase().contains('MLX'),
        isAudio: j['is_audio'] == true || j['has_audio_input'] == true || _asString(j['id']).toLowerCase().contains('audio'),
        capabilities: (j['capabilities'] is Map) ? Map<String, dynamic>.from(j['capabilities'] as Map) : const {},
        baseModel: _asString(j['base_model']),
        loaded: j['loaded'] == true,
        quant: _asString(j['quant']),
        contextLength: _asInt(j['max_context_length']) ?? _asInt(j['native_context_length']),
      );

  /// A V1 (/v1/models) entry merged with the rich /api/models/list entry.
  ModelInfo mergeRuntime(dynamic v1) {
    if (v1 is! Map) return this;
    return ModelInfo(
      id: id,
      name: name,
      isVision: isVision,
      isEmbedding: isEmbedding,
      isLora: isLora,
      isGguf: isGguf,
      isMlx: isMlx,
      isAudio: isAudio,
      baseModel: baseModel,
      loaded: v1['loaded'] == true,
      quant: _asString(v1['quant'], quant),
      contextLength: _asInt(v1['max_context_length']) ?? _asInt(v1['native_context_length']) ?? contextLength,
      capabilities: capabilities,
    );
  }

  /// Leaf name for the card title ('Qwen3.5-4B-MTP-GGUF' from 'unsloth/…').
  String get title {
    final n = (name.isEmpty || name == id) ? id : name;
    return n.split('/').last;
  }

  String get shortName {
    final n = name.isEmpty ? id : name;
    return n.length > 42 ? '${n.substring(0, 40)}…' : n;
  }
}

class HubModel {
  final String id;
  final String displayName;
  final String path;
  final int sizeBytes;
  final String format;
  final String runtime;
  final Map<String, dynamic> capabilities;

  HubModel({
    required this.id,
    required this.displayName,
    required this.path,
    required this.sizeBytes,
    required this.format,
    required this.runtime,
    required this.capabilities,
  });

  factory HubModel.fromJson(Map<String, dynamic> j) => HubModel(
        id: _asString(j['id']),
        displayName: _asString(j['display_name'], _asString(j['id'])),
        path: _asString(j['path']),
        sizeBytes: _asInt(j['size_bytes']) ?? 0,
        format: _asString(j['model_format']),
        runtime: _asString(j['runtime']),
        capabilities: (j['capabilities'] is Map) ? Map<String, dynamic>.from(j['capabilities']) : {},
      );

  String get sizeLabel {
    final gb = sizeBytes / (1024 * 1024 * 1024);
    if (gb >= 1) return '${gb.toStringAsFixed(1)} GB';
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
}

class TrainRun {
  final String id;
  final String status;
  final String modelName;
  final String projectName;
  final String datasetName;
  final String startedAt;
  final String endedAt;
  final int totalSteps;
  final int finalStep;
  final double? finalLoss;
  final double durationSeconds;
  final String errorMessage;
  final List<double> lossSparkline;
  final String displayName;
  final String outputDir;
  final bool canResume;
  final String resumeBlockedReason;
  final bool artifactsAvailable;
  final double gpuPeakGb;

  TrainRun({
    required this.id,
    required this.status,
    required this.modelName,
    required this.projectName,
    required this.datasetName,
    required this.startedAt,
    required this.endedAt,
    required this.totalSteps,
    required this.finalStep,
    required this.finalLoss,
    required this.durationSeconds,
    required this.errorMessage,
    required this.lossSparkline,
    this.displayName = '',
    this.outputDir = '',
    this.canResume = false,
    this.resumeBlockedReason = '',
    this.artifactsAvailable = false,
    this.gpuPeakGb = 0,
  });

  factory TrainRun.fromJson(Map<String, dynamic> j) => TrainRun(
        id: _asString(j['id']),
        status: _asString(j['status'], 'unknown'),
        modelName: _asString(j['model_name']),
        projectName: _asString(j['project_name']),
        datasetName: _asString(j['dataset_name']),
        startedAt: _asString(j['started_at']),
        endedAt: _asString(j['ended_at']),
        totalSteps: _asInt(j['total_steps']) ?? 0,
        finalStep: _asInt(j['final_step']) ?? 0,
        finalLoss: _asDouble(j['final_loss']),
        durationSeconds: _asDouble(j['duration_seconds']) ?? 0,
        errorMessage: _asString(j['error_message']),
        lossSparkline: (j['loss_sparkline'] is List)
            ? (j['loss_sparkline'] as List).map((e) => _asDouble(e) ?? 0).toList()
            : [],
        displayName: _asString(j['display_name']),
        outputDir: _asString(j['output_dir']),
        canResume: j['can_resume'] == true,
        resumeBlockedReason: _asString(j['resume_blocked_reason']),
        artifactsAvailable: j['artifacts_available'] == true,
        gpuPeakGb: (_asDouble(j['gpu_peak_allocated_bytes']) ?? 0) / (1024 * 1024 * 1024),
      );

  bool get isRunning => status == 'running' || status == 'starting' || status == 'queued';
  bool get isError => status == 'error' || status == 'failed';
  bool get isDone => status == 'completed' || status == 'finished';

  double get progress => totalSteps > 0 ? (finalStep / totalSteps).clamp(0, 1) : 0;
}

class TrainStatus {
  final String jobId;
  final String phase;
  final bool running;
  final String message;
  final String? error;
  final String modelName;
  final double epoch;
  final int step;
  final int totalSteps;
  final double? loss;
  final double? learningRate;
  final double? elapsedSeconds;
  final double? etaSeconds;
  final String outputDir;
  final List<String> warnings;
  final double? loadProgress;
  final String loadStage;

  TrainStatus({
    required this.jobId,
    required this.phase,
    required this.running,
    required this.message,
    this.error,
    required this.modelName,
    required this.epoch,
    required this.step,
    required this.totalSteps,
    this.loss,
    this.learningRate,
    this.elapsedSeconds,
    this.etaSeconds,
    required this.outputDir,
    this.warnings = const [],
    this.loadProgress,
    this.loadStage = '',
  });

  factory TrainStatus.fromJson(Map<String, dynamic> j) {
    final d = (j['details'] is Map) ? Map<String, dynamic>.from(j['details']) : <String, dynamic>{};
    return TrainStatus(
      jobId: _asString(j['job_id']),
      phase: _asString(j['phase'], 'idle'),
      running: j['is_training_running'] == true,
      message: _asString(j['message']),
      error: j['error'] == null ? null : _asString(j['error']),
      modelName: _asString(d['model'] ?? j['model_name'], ''),
      epoch: _asDouble(d['epoch']) ?? 0,
      step: _asInt(d['step']) ?? 0,
      totalSteps: _asInt(d['total_steps']) ?? 0,
      loss: _asDouble(d['loss']),
      learningRate: _asDouble(d['learning_rate']),
      elapsedSeconds: _asDouble(d['elapsed_seconds']),
      etaSeconds: _asDouble(d['eta_seconds']),
      outputDir: _asString(d['output_dir']),
      warnings: j['warnings'] is List ? [for (final w in j['warnings'] as List) if (w != null) w.toString()] : const [],
      loadProgress: _asDouble(d['model_load_progress'] ?? d['download_progress'] ?? d['progress']),
      loadStage: _asString(d['model_load_stage'] ?? d['stage']),
    );
  }

  double get progress => totalSteps > 0 ? (step / totalSteps).clamp(0, 1) : 0;
}

class TrainMetrics {
  final List<double> loss;
  final List<double> lr;
  final List<double> steps;
  final List<double> gradNorm;
  final double? currentLoss;
  final double? currentLr;
  final int? currentStep;

  TrainMetrics({
    required this.loss,
    required this.lr,
    required this.steps,
    required this.gradNorm,
    this.currentLoss,
    this.currentLr,
    this.currentStep,
  });

  factory TrainMetrics.fromJson(Map<String, dynamic> j) {
    List<double> nums(dynamic v) =>
        v is List ? v.map((e) => _asDouble(e) ?? 0).toList() : <double>[];
    return TrainMetrics(
      loss: nums(j['loss_history']),
      lr: nums(j['lr_history']),
      steps: nums(j['step_history']),
      gradNorm: nums(j['grad_norm_history']),
      currentLoss: _asDouble(j['current_loss']),
      currentLr: _asDouble(j['current_lr']),
      currentStep: _asInt(j['current_step']),
    );
  }

  bool get isEmpty => loss.isEmpty && lr.isEmpty && gradNorm.isEmpty;
}

class SystemSnapshot {
  final String platform;
  final String pythonVersion;
  final String backend;
  final int cpuCount;
  final double cpuUsage;
  final double memTotalGb;
  final double memAvailableGb;
  final double memPercentUsed;
  final double diskTotalGb;
  final double diskFreeGb;
  final double diskPercentUsed;
  final bool gpuAvailable;
  final String gpuName;
  final double vramUsedGb;
  final double vramTotalGb;
  final double gpuUtilPct;
  final double gpuTempC;
  final double? powerDrawW;
  final double uptimeSeconds;

  SystemSnapshot({
    required this.platform,
    required this.pythonVersion,
    required this.backend,
    required this.cpuCount,
    required this.cpuUsage,
    required this.memTotalGb,
    required this.memAvailableGb,
    required this.memPercentUsed,
    required this.diskTotalGb,
    required this.diskFreeGb,
    required this.diskPercentUsed,
    required this.gpuAvailable,
    required this.gpuName,
    required this.vramUsedGb,
    required this.vramTotalGb,
    required this.gpuUtilPct,
    required this.gpuTempC,
    this.powerDrawW,
    required this.uptimeSeconds,
  });

  factory SystemSnapshot.fromJson(Map<String, dynamic> j) {
    final cpu = (j['cpu'] is Map) ? Map<String, dynamic>.from(j['cpu']) : <String, dynamic>{};
    final mem = (j['memory'] is Map) ? Map<String, dynamic>.from(j['memory']) : <String, dynamic>{};
    final disk = (j['disk'] is Map) ? Map<String, dynamic>.from(j['disk']) : <String, dynamic>{};
    final gpu = (j['gpu'] is Map) ? Map<String, dynamic>.from(j['gpu']) : <String, dynamic>{};
    final devices = (gpu['devices'] is List) ? gpu['devices'] as List : const [];
    final dev = devices.isNotEmpty && devices.first is Map
        ? Map<String, dynamic>.from(devices.first as Map)
        : <String, dynamic>{};
    return SystemSnapshot(
      platform: _asString(j['platform']),
      pythonVersion: _asString(j['python_version']),
      backend: _asString(j['device_backend']),
      cpuCount: _asInt(j['cpu_count']) ?? _asInt(cpu['logical_count']) ?? 0,
      cpuUsage: _asDouble(cpu['usage_percent']) ?? 0,
      memTotalGb: _asDouble(mem['total_gb']) ?? 0,
      memAvailableGb: _asDouble(mem['available_gb']) ?? 0,
      memPercentUsed: _asDouble(mem['percent_used']) ?? 0,
      diskTotalGb: _asDouble(disk['total_gb']) ?? 0,
      diskFreeGb: _asDouble(disk['free_gb']) ?? 0,
      diskPercentUsed: _asDouble(disk['percent_used']) ?? 0,
      gpuAvailable: gpu['available'] == true,
      gpuName: _asString(dev['name'], _asString(gpu['backend'], 'GPU')),
      vramUsedGb: _asDouble(dev['vram_used_gb']) ?? _asDouble(gpu['vram_used_gb']) ?? 0,
      vramTotalGb: _asDouble(dev['memory_total_gb']) ?? _asDouble(gpu['vram_total_gb']) ?? 0,
      gpuUtilPct: _asDouble(dev['gpu_utilization_pct']) ?? _asDouble(gpu['gpu_utilization_pct']) ?? 0,
      gpuTempC: _asDouble(dev['temperature_c']) ?? _asDouble(gpu['temperature_c']) ?? 0,
      powerDrawW: _asDouble(dev['power_draw_w']) ?? _asDouble(gpu['power_draw_w']),
      uptimeSeconds: _asDouble(j['uptime_seconds']) ?? 0,
    );
  }
}

class ExportStatus {
  final String? checkpoint;
  final bool active;
  final String? lastOpId;
  final String? lastOpKind;
  final String? lastOpStatus;
  final String? lastOpOutputPath;
  final String? lastOpError;
  final bool isVision;
  final bool isPeft;

  ExportStatus({
    this.checkpoint,
    required this.active,
    this.lastOpId,
    this.lastOpKind,
    this.lastOpStatus,
    this.lastOpOutputPath,
    this.lastOpError,
    required this.isVision,
    required this.isPeft,
  });

  factory ExportStatus.fromJson(Map<String, dynamic> j) => ExportStatus(
        checkpoint: j['current_checkpoint']?.toString(),
        active: j['is_export_active'] == true,
        lastOpId: j['last_op_id']?.toString(),
        lastOpKind: j['last_op_kind']?.toString(),
        lastOpStatus: j['last_op_status']?.toString(),
        lastOpOutputPath: j['last_op_output_path']?.toString(),
        lastOpError: j['last_op_error']?.toString(),
        isVision: j['is_vision'] == true,
        isPeft: j['is_peft'] == true,
      );
}

class DatasetItem {
  final String id;
  final String name;
  final String source;
  final int rows;

  /// Server filesystem path when this is a local upload (needed by `local_datasets`).
  final String localPath;

  DatasetItem({
    required this.id,
    required this.name,
    required this.source,
    required this.rows,
    this.localPath = '',
  });

  /// The value to send inside `local_datasets` so the server can open the file.
  String get datasetRef => localPath.isNotEmpty ? localPath : (id.startsWith('ref:') ? id : '');

  factory DatasetItem.fromJson(Map<String, dynamic> j) {
    final path = _asString(j['path']);
    return DatasetItem(
      id: _asString(j['id'] ?? (path.isNotEmpty ? path : null) ?? j['name']),
      name: _asString(j['label'] ?? j['name'] ?? j['display_name'] ?? j['id'] ?? path),
      source: _asString(j['source'] ?? path),
      rows: _asInt(j['rows']) ?? _asInt(j['num_rows']) ?? _asInt(j['row_count']) ?? 0,
      localPath: path,
    );
  }
}

class ApiKeyItem {
  final int id;
  final String name;
  final String prefix;
  final String createdAt;
  final String? lastUsedAt;
  final bool active;

  ApiKeyItem({
    required this.id,
    required this.name,
    required this.prefix,
    required this.createdAt,
    this.lastUsedAt,
    required this.active,
  });

  factory ApiKeyItem.fromJson(Map<String, dynamic> j) => ApiKeyItem(
        id: _asInt(j['id']) ?? 0,
        name: _asString(j['name'], 'key'),
        prefix: _asString(j['key_prefix']),
        createdAt: _asString(j['created_at']),
        lastUsedAt: j['last_used_at']?.toString(),
        active: j['is_active'] == true,
      );
}

/// A saved external provider configured in Studio (OpenRouter, OpenAI, Anthropic,
/// or a Custom endpoint such as LM Studio / Ollama / any OpenAI-compatible URL).
class StudioProvider {
  final String id;
  final String providerType;
  final String displayName;
  final String baseUrl;
  final String apiType;
  final bool isEnabled;
  final String authStatus;
  final bool hasApiKey;
  final List<String> models;

  StudioProvider({
    required this.id,
    required this.providerType,
    required this.displayName,
    required this.baseUrl,
    required this.apiType,
    required this.isEnabled,
    required this.authStatus,
    required this.hasApiKey,
    required this.models,
  });

  factory StudioProvider.fromJson(Map<String, dynamic> j) {
    final ms = <String>[];
    dynamic raw = j['models'];
    if (raw is List) {
      for (final m in raw) {
        if (m is String && m.trim().isNotEmpty) ms.add(m.trim());
      }
    }
    return StudioProvider(
      id: _asString(j['id']),
      providerType: _asString(j['provider_type'], 'custom'),
      displayName: _asString(j['display_name'], _asString(j['provider_type'], 'Provider')),
      baseUrl: _asString(j['base_url']),
      apiType: _asString(j['api_type'], 'chat_completions'),
      isEnabled: j['is_enabled'] == true,
      authStatus: _asString(j['auth_status'], 'disconnected'),
      hasApiKey: j['has_api_key'] == true,
      models: ms,
    );
  }

  bool get isCustom => providerType == 'custom';
}

/// A model served by an external provider instead of this Studio host.
///
/// Studio addresses these with a synthetic thread model id of the form
/// `external::<providerId>::<urlEncoded model>` and a chat completion carries
/// `provider_id` / `provider_type` / `external_model` alongside the model name —
/// nothing is loaded or downloaded on the Studio host.
class ExternalModel {
  final String providerId;
  final String providerType;
  final String providerName;
  final String providerBaseUrl;
  final String apiType;
  final String model;

  const ExternalModel({
    required this.providerId,
    required this.providerType,
    required this.providerName,
    required this.providerBaseUrl,
    this.apiType = 'chat_completions',
    required this.model,
  });

  factory ExternalModel.fromProvider(StudioProvider p, String model) => ExternalModel(
        providerId: p.id,
        providerType: p.providerType,
        providerName: p.displayName,
        providerBaseUrl: p.baseUrl,
        apiType: p.apiType,
        model: model,
      );

  static const _prefix = 'external::';

  String get threadModelId => '$_prefix$providerId::${Uri.encodeComponent(model)}';

  String get shortName => model.length > 42 ? '${model.substring(0, 40)}…' : model;

  /// Parses a Studio thread `modelId` such as `external::<pid>::<model>`.
  static ExternalModel? tryParse(String modelId) {
    if (!modelId.startsWith(_prefix)) return null;
    final rest = modelId.substring(_prefix.length);
    final i = rest.indexOf('::');
    if (i <= 0) return null;
    final pid = rest.substring(0, i);
    var raw = rest.substring(i + 2);
    try {
      raw = Uri.decodeComponent(raw);
    } catch (_) {}
    if (raw.isEmpty) return null;
    return ExternalModel(
      providerId: pid,
      providerType: 'custom',
      providerName: 'Provider',
      providerBaseUrl: '',
      model: raw,
    );
  }

  /// Same model, filled in with the provider's display name / type / URL.
  ExternalModel withProvider(StudioProvider p) => ExternalModel(
        providerId: providerId.isEmpty ? p.id : providerId,
        providerType: p.providerType,
        providerName: p.displayName,
        providerBaseUrl: p.baseUrl,
        apiType: p.apiType,
        model: model,
      );
}
