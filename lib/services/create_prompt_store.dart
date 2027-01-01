import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/create_prompt_library.dart';

/// Local, private persistence for the Create studio: prompt history per kind,
/// saved prompts, starred idea ids, and hidden (dismissed) idea ids.
class CreatePromptStore {
  CreatePromptStore({this.prefs});

  final SharedPreferences? prefs;

  static const String keyPrefix = 'create.prompts.v1.';
  static const String savedKey = '${keyPrefix}saved';
  static const String starredIdeasKey = '${keyPrefix}starredIdeas';
  static const String hiddenIdeasKey = '${keyPrefix}hiddenIdeas';

  static String historyKey(String kind) => '${keyPrefix}history.$kind';

  Future<SharedPreferences> _getPrefs() async =>
      prefs ?? await SharedPreferences.getInstance();

  Future<List<String>> loadHistory(String kind) async {
    final p = await _getPrefs();
    return _readStringList(p, historyKey(kind));
  }

  Future<List<String>> recordPrompt(String kind, String prompt) async {
    final p = await _getPrefs();
    final key = historyKey(kind);
    final current = _readStringList(p, key);
    final next = recordPromptInHistory(current, prompt);
    try {
      await p.setStringList(key, List<String>.from(next));
    } catch (_) {
      // Never surface storage failures to the UI.
    }
    return next;
  }

  Future<void> clearHistory(String kind) async {
    final p = await _getPrefs();
    try {
      await p.remove(historyKey(kind));
    } catch (_) {
      // Ignore storage failures.
    }
  }

  Future<List<SavedPromptItem>> loadSavedPrompts(String kind) async {
    final all = await _loadAllSavedPrompts();
    final k = kind.trim().toLowerCase();
    if (k.isEmpty) return all;
    return List<SavedPromptItem>.unmodifiable(
      all.where((e) => e.kind.toLowerCase() == k),
    );
  }

  Future<SavedPromptItem> savePrompt({
    required String title,
    required String text,
    required String kind,
  }) async {
    final textTrimmed = text.trim();
    final titleTrimmed = title.trim();
    final safeTitle = titleTrimmed.isNotEmpty
        ? titleTrimmed
        : (textTrimmed.length <= 32
            ? textTrimmed
            : textTrimmed.substring(0, 32).trim());
    final now = DateTime.now();
    final item = SavedPromptItem(
      id: 'sp_${now.microsecondsSinceEpoch}',
      title: safeTitle,
      text: textTrimmed,
      kind: kind.trim().toLowerCase().isEmpty ? 'image' : kind.trim().toLowerCase(),
      createdAtMs: now.millisecondsSinceEpoch,
    );
    final p = await _getPrefs();
    final current = _decodeAll(p);
    final next = upsertSavedPromptInList(current, item);
    try {
      await p.setString(savedKey, encodeSavedPromptList(next));
    } catch (_) {
      // Never surface storage failures to the UI.
    }
    return item;
  }

  Future<void> deleteSavedPrompt(String id) async {
    final p = await _getPrefs();
    final current = _decodeAll(p);
    final next = current.where((e) => e.id != id).toList(growable: false);
    try {
      await p.setString(savedKey, encodeSavedPromptList(next));
    } catch (_) {
      // Ignore storage failures.
    }
  }

  Future<Set<String>> loadStarredIdeaIds() async {
    final p = await _getPrefs();
    return Set<String>.unmodifiable(_readStringList(p, starredIdeasKey));
  }

  Future<Set<String>> toggleStarredIdea(String id) async {
    final p = await _getPrefs();
    final current = _readStringList(p, starredIdeasKey).toSet();
    if (!current.remove(id)) current.add(id);
    final next = current.toList(growable: false);
    try {
      await p.setStringList(starredIdeasKey, next);
    } catch (_) {
      // Ignore storage failures.
    }
    return Set<String>.unmodifiable(current);
  }

  Future<Set<String>> loadHiddenIdeaIds() async {
    final p = await _getPrefs();
    return Set<String>.unmodifiable(_readStringList(p, hiddenIdeasKey));
  }

  Future<Set<String>> hideIdea(String id) async {
    final p = await _getPrefs();
    final current = _readStringList(p, hiddenIdeasKey).toSet();
    current.add(id);
    try {
      await p.setStringList(hiddenIdeasKey, current.toList(growable: false));
    } catch (_) {
      // Ignore storage failures.
    }
    return Set<String>.unmodifiable(current);
  }

  Future<List<SavedPromptItem>> _loadAllSavedPrompts() async {
    final p = await _getPrefs();
    return _decodeAll(p);
  }

  List<SavedPromptItem> _decodeAll(SharedPreferences p) {
    String? raw;
    try {
      raw = p.getString(savedKey);
    } catch (_) {
      raw = null;
    }
    return decodeSavedPromptList(raw);
  }

  /// Reads a string list, falling back to JSON-encoded strings and finally an
  /// empty list so corrupt stored values never throw.
  List<String> _readStringList(SharedPreferences p, String key) {
    try {
      final list = p.getStringList(key);
      if (list != null) return List<String>.from(list);
    } catch (_) {
      // Wrong stored type; fall through to JSON fallback / getString.
    }
    try {
      final raw = p.getString(key);
      if (raw == null || raw.isEmpty) return const <String>[];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return <String>[
          for (final element in decoded)
            if (element is String && element.trim().isNotEmpty)
              element.trim(),
        ];
      }
    } catch (_) {
      // Corrupt payload; treat as empty.
    }
    return const <String>[];
  }
}
