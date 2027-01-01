import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// On-device chat archive.
///
/// The Studio server copy is best-effort (it fails when the link drops, when a
/// reply errors out, or when auth is mid-refresh) — this store is the source of
/// truth, so a conversation survives dropped streams, failed syncs, restarts
/// and offline launches.
class ChatStore {
  static const _kIndex = 'unsloth.chat.index.v1';
  static String _kThread(String id) => 'unsloth.chat.thread.$id';

  SharedPreferences? _prefs;

  Future<SharedPreferences> _p() async => _prefs ??= await SharedPreferences.getInstance();

  /// Writes the whole thread (metadata + messages) to disk.
  Future<void> save(ChatThread t, List<ChatMessage> msgs) async {
    final p = await _p();
    final payload = {
      'thread': t.toJson(),
      'messages': [for (final m in msgs) if (!m.streaming) m.toLocalJson()],
    };
    await p.setString(_kThread(t.id), jsonEncode(payload));
    final idx = (p.getStringList(_kIndex) ?? <String>[]).toList();
    if (!idx.contains(t.id)) {
      idx.add(t.id);
      await p.setStringList(_kIndex, idx);
    }
  }

  /// Updates just the thread metadata (title, model, archive flag).
  Future<void> saveMeta(ChatThread t) async {
    final p = await _p();
    final raw = p.getString(_kThread(t.id));
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      j['thread'] = t.toJson();
      await p.setString(_kThread(t.id), jsonEncode(j));
    } catch (_) {}
  }

  Future<List<ChatThread>> threads() async {
    final p = await _p();
    final idx = p.getStringList(_kIndex) ?? const <String>[];
    final out = <ChatThread>[];
    for (final id in idx) {
      final raw = p.getString(_kThread(id));
      if (raw == null) continue;
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        final t = ChatThread.fromJson(Map<String, dynamic>.from(j['thread'] as Map));
        final msgs = (j['messages'] is List) ? (j['messages'] as List) : const [];
        t.messageCount = msgs.length;
        out.add(t);
      } catch (_) {}
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<List<ChatMessage>> messages(String id) async {
    final p = await _p();
    final raw = p.getString(_kThread(id));
    if (raw == null) return const [];
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final list = (j['messages'] is List) ? j['messages'] as List : const [];
      final out = <ChatMessage>[];
      for (final m in list) {
        if (m is Map) out.add(ChatMessage.fromLocalJson(Map<String, dynamic>.from(m)));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> delete(String id) async {
    final p = await _p();
    await p.remove(_kThread(id));
    final idx = (p.getStringList(_kIndex) ?? <String>[]).toList();
    if (idx.remove(id)) await p.setStringList(_kIndex, idx);
  }
}
