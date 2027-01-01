import 'api_client.dart';
import 'models.dart';

/// Generation preset state returned by Studio's settings endpoints.
class GenerationPresetBundle {
  final String activePreset;
  final Map<String, dynamic> currentParams;
  final List<Map<String, dynamic>> customPresets; // each: {name: String, params: Map}
  final bool saved;

  const GenerationPresetBundle({
    required this.activePreset,
    required this.currentParams,
    required this.customPresets,
    required this.saved,
  });

  Map<String, dynamic>? paramsFor(String name) {
    if (name == 'Default') {
      return activePreset == 'Default' ? currentParams : null;
    }
    for (final p in customPresets) {
      if ((p['name'] ?? '').toString() == name) {
        final raw = p['params'];
        if (raw is Map) return Map<String, dynamic>.from(raw);
      }
    }
    return null;
  }

  List<String> get names => [
        'Default',
        for (final p in customPresets) (p['name'] ?? '').toString(),
      ]..removeWhere((n) => n.isEmpty);
}

/// Sanitizes preset params against Studio's OpenAPI schemas (both schemas have
/// `additionalProperties: false`, so unknown keys would cause a 422).
Map<String, dynamic> sanitizeGenerationParams(String kind, Map<String, dynamic> params) {
  int toInt(Object? v, int fallback, int min, int max, {int multipleOf = 1}) {
    int out = fallback;
    if (v is num) {
      out = v.round();
    } else if (v is String) {
      out = double.tryParse(v)?.round() ?? fallback;
    }
    out = out.clamp(min, max);
    if (multipleOf > 1) {
      out = ((out / multipleOf).round() * multipleOf).clamp(min, max);
      if (out % multipleOf != 0) out = (out ~/ multipleOf) * multipleOf;
      if (out < min) out = min;
    }
    return out;
  }

  double toDouble(Object? v, double fallback, double min, double max) {
    double out = fallback;
    if (v is num) {
      out = v.toDouble();
    } else if (v is String) {
      out = double.tryParse(v) ?? fallback;
    }
    return out.clamp(min, max);
  }

  if (kind == 'video') {
    final out = <String, dynamic>{
      'negativePrompt': (params['negativePrompt'] ?? '').toString(),
      'width': toInt(params['width'], 768, 32, 2048, multipleOf: 16),
      'height': toInt(params['height'], 512, 32, 2048, multipleOf: 16),
      'durationSeconds': toDouble(params['durationSeconds'], 3, 0.05, 3600),
      'steps': toInt(params['steps'], 8, 1, 100),
      'guidance': toDouble(params['guidance'], 1, 0, 20),
      'flowShift': params['flowShift'] is num ? (params['flowShift'] as num).toDouble() : null,
      'audioFlowShift': params['audioFlowShift'] is num ? (params['audioFlowShift'] as num).toDouble() : null,
      'fps': params['fps'] is num ? (params['fps'] as num).round() : null,
    };
    return out;
  }

  return <String, dynamic>{
    'negativePrompt': (params['negativePrompt'] ?? '').toString(),
    'width': toInt(params['width'], 1024, 256, 6272, multipleOf: 16),
    'height': toInt(params['height'], 1024, 256, 6272, multipleOf: 16),
    'steps': toInt(params['steps'], 9, 1, 100),
    'guidance': toDouble(params['guidance'], 0, 0, 20),
    'batchSize': toInt(params['batchSize'], 1, 1, 32),
    'runs': toInt(params['runs'], 1, 1, 16),
  };
}

/// Orders [items] so pinned ids appear first in pin order, then unpinned items
/// in their original relative order. Pure and unit-testable.
List<T> sortPinnedFirst<T>(List<T> items, List<String> pinnedIds, String Function(T) idOf) {
  if (pinnedIds.isEmpty) return List<T>.of(items);
  final pinnedRank = <String, int>{};
  for (var i = 0; i < pinnedIds.length; i++) {
    pinnedRank.putIfAbsent(pinnedIds[i], () => i);
  }
  final pinned = <T>[];
  final rest = <T>[];
  for (final item in items) {
    if (pinnedRank.containsKey(idOf(item))) {
      pinned.add(item);
    } else {
      rest.add(item);
    }
  }
  pinned.sort((a, b) => pinnedRank[idOf(a)]!.compareTo(pinnedRank[idOf(b)]!));
  return [...pinned, ...rest];
}

/// Pure next-pins calculation used by chat pin toggles.
List<String> computeNextPins(List<String> current, String id, bool pinned) {
  final next = current.where((x) => x != id).toList();
  if (pinned) next.insert(0, id);
  return next;
}

/// Studio endpoints for generation presets and ordered chat pins.
extension CreateApiExt on StudioApi {
  static GenerationPresetBundle _parseBundle(dynamic j) {
    if (j is! Map) {
      return const GenerationPresetBundle(
        activePreset: 'Default',
        currentParams: {},
        customPresets: [],
        saved: false,
      );
    }
    final custom = <Map<String, dynamic>>[];
    if (j['customPresets'] is List) {
      for (final item in j['customPresets'] as List) {
        if (item is Map) custom.add(Map<String, dynamic>.from(item));
      }
    }
    return GenerationPresetBundle(
      activePreset: (j['activePreset'] ?? 'Default').toString(),
      currentParams: j['currentParams'] is Map ? Map<String, dynamic>.from(j['currentParams'] as Map) : {},
      customPresets: custom,
      saved: j['saved'] == true,
    );
  }

  Future<GenerationPresetBundle> getGenerationPresets(String kind) async {
    return _parseBundle(await get('/api/settings/generation-presets/$kind'));
  }

  Future<GenerationPresetBundle> selectGenerationPreset(
    String kind,
    String activePreset,
    Map<String, dynamic> currentParams,
  ) async {
    final clean = sanitizeGenerationParams(kind, currentParams);
    final j = await put('/api/settings/generation-presets/$kind', {
      'activePreset': activePreset.length > 80 ? activePreset.substring(0, 80) : activePreset,
      'currentParams': clean,
    });
    return _parseBundle(j);
  }

  Future<void> saveCustomGenerationPreset(String kind, String name, Map<String, dynamic> params) async {
    await put('/api/settings/generation-presets/$kind/custom', {
      'name': name,
      'params': sanitizeGenerationParams(kind, params),
    });
  }

  Future<void> deleteCustomGenerationPreset(String kind, String name) async {
    await delete('/api/settings/generation-presets/$kind/custom', {'name': name});
  }

  /// GET /api/chat/pins -> `{pinnedIds: [...]}`.
  Future<List<String>> loadChatPins() async {
    final j = await get('/api/chat/pins');
    if (j is Map && j['pinnedIds'] is List) {
      return (j['pinnedIds'] as List).map((e) => e.toString()).toList();
    }
    return const [];
  }

  /// Toggles a chat pin via Studio's conditional settings write, matching the
  /// web client's compare-and-set protocol. Returns the authoritative list.
  Future<List<String>> setChatPinned(String threadId, bool pinned) async {
    // Read current pins (authoritative pin endpoint first, fall back to settings).
    List<String>? current;
    try {
      current = await loadChatPins();
    } catch (_) {
      current = null;
    }
    var expectedAbsent = false;
    if (current == null || current.isEmpty) {
      try {
        final raw = await get('/api/chat/settings');
        final settings = raw is Map && raw['settings'] is Map ? Map<String, dynamic>.from(raw['settings'] as Map) : <String, dynamic>{};
        if (settings.containsKey('pinnedChatIds') && settings['pinnedChatIds'] is List) {
          current = (settings['pinnedChatIds'] as List).map((e) => e.toString()).toList();
        } else {
          expectedAbsent = true;
          current ??= const [];
        }
      } catch (_) {
        expectedAbsent = true;
        current ??= const [];
      }
    }
    final next = computeNextPins(current, threadId, pinned);
    final body = <String, dynamic>{
      'expected': expectedAbsent ? <String, dynamic>{} : {'pinnedChatIds': current},
      'expectedAbsent': expectedAbsent ? <String>['pinnedChatIds'] : <String>[],
      'patch': {'pinnedChatIds': next},
      'unpinnedChatIds': pinned ? <String>[] : [threadId],
    };
    final res = await post('/api/chat/settings/compare-and-set', body);
    if (res is Map) {
      if (res['settings'] is Map && (res['settings'] as Map)['pinnedChatIds'] is List) {
        final list = ((res['settings'] as Map)['pinnedChatIds'] as List).map((e) => e.toString()).toList();
        if (res['applied'] != false) return list;
      }
    }
    // Conflict or unexpected body: adopt server state.
    try {
      return await loadChatPins();
    } catch (_) {
      return next;
    }
  }

  /// Server-side full-text search across chat messages -> matching thread ids.
  Future<Set<String>> searchChatMessageThreadIds(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const <String>{};
    final j = await post('/api/chat/messages:search', {
      'terms': [q],
    });
    final ids = <String>{};
    if (j is Map && j['matches'] is List) {
      for (final m in j['matches'] as List) {
        if (m is Map) {
          for (final k in ['userThreadIds', 'otherThreadIds']) {
            if (m[k] is List) {
              for (final id in m[k] as List) {
                ids.add(id.toString());
              }
            }
          }
        }
      }
    }
    return ids;
  }
}


/// Builds a clean, shareable Markdown transcript for a chat thread.
String buildChatMarkdown(ChatThread thread, List<ChatMessage> messages) {
  final buf = StringBuffer();
  buf.writeln('# ${thread.title.isEmpty ? 'Untitled chat' : thread.title}');
  buf.writeln();
  buf.writeln('Exported from Unsloth Studio · ${_formatDate(thread.updatedAtDate)}');
  buf.writeln();
  for (final m in messages) {
    final role = m.role.toLowerCase();
    if (role == 'system') continue;
    final label = role == 'user' ? 'You' : 'Assistant';
    buf.writeln('## $label');
    if (m.text.trim().isNotEmpty) {
      buf.writeln();
      buf.writeln(m.text.trim());
    }
    buf.writeln();
    buf.writeln('---');
    buf.writeln();
  }
  return buf.toString().trimRight();
}

String _formatDate(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}
