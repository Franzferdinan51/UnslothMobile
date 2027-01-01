import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// What sending while a reply is still streaming should do.
enum FollowUpMode {
  /// Hold the message and send it when the current reply finishes.
  queue,

  /// Stop the current reply (its partial text is kept) and send this now.
  steer,
}

/// One message waiting its turn in a chat's follow-up queue.
class QueuedFollowUp {
  final String id;
  final String text;

  /// Ready-to-send content parts (text and/or attachments).
  final List<ChatPart> parts;

  /// Studio-shaped attachment records (metadata only, no bytes).
  final List<Map<String, dynamic>> attachments;
  final int createdAt;

  const QueuedFollowUp({
    required this.id,
    required this.text,
    this.parts = const [],
    this.attachments = const [],
    required this.createdAt,
  });

  /// Only plain-text items are written to disk: media parts hold large
  /// base64 payloads that do not belong in preferences.
  bool get persistable =>
      attachments.isEmpty && parts.every((p) => p.type == 'text');

  String get label {
    final t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isNotEmpty) return t;
    if (attachments.isEmpty) return '(empty)';
    return attachments.length == 1
        ? 'Attachment'
        : '${attachments.length} attachments';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'at': createdAt,
      };

  factory QueuedFollowUp.fromJson(Map<String, dynamic> j) {
    final text = (j['text'] ?? '').toString();
    return QueuedFollowUp(
      id: (j['id'] ?? '').toString(),
      text: text,
      parts: [if (text.isNotEmpty) ChatPart('text', text)],
      createdAt: j['at'] is num ? (j['at'] as num).toInt() : 0,
    );
  }
}

/// Per-chat follow-up queues plus the queue/steer preference.
///
/// Lives on AppState so a queued message survives leaving the chat page and
/// plain-text queues survive an app restart.
class FollowUpQueue extends ChangeNotifier {
  static const _modeKey = 'unsloth.followup.mode';
  static String _itemsKey(String threadId) => 'unsloth.followup.$threadId';

  FollowUpMode _mode = FollowUpMode.queue;
  FollowUpMode get mode => _mode;
  bool get isSteer => _mode == FollowUpMode.steer;

  final Map<String, List<QueuedFollowUp>> _byThread = {};
  final Set<String> _loaded = {};
  bool _modeLoaded = false;

  List<QueuedFollowUp> items(String threadId) =>
      List.unmodifiable(_byThread[threadId] ?? const <QueuedFollowUp>[]);

  bool hasItems(String threadId) => (_byThread[threadId]?.isNotEmpty ?? false);

  Future<void> loadMode() async {
    if (_modeLoaded) return;
    _modeLoaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      final m = p.getString(_modeKey);
      if (m == 'steer' && _mode != FollowUpMode.steer) {
        _mode = FollowUpMode.steer;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> setMode(FollowUpMode m) async {
    if (_mode == m) return;
    _mode = m;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_modeKey, m == FollowUpMode.steer ? 'steer' : 'queue');
    } catch (_) {}
  }

  Future<void> toggleMode() =>
      setMode(_mode == FollowUpMode.queue ? FollowUpMode.steer : FollowUpMode.queue);

  /// Restores a saved queue for [threadId] (idempotent).
  Future<void> load(String threadId) async {
    if (_loaded.contains(threadId)) return;
    _loaded.add(threadId);
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_itemsKey(threadId));
      if (raw == null || raw.isEmpty) return;
      final j = jsonDecode(raw);
      if (j is! List) return;
      final restored = <QueuedFollowUp>[];
      for (final e in j) {
        if (e is Map) {
          try {
            restored.add(QueuedFollowUp.fromJson(Map<String, dynamic>.from(e)));
          } catch (_) {}
        }
      }
      if (restored.isEmpty) return;
      final existing = _byThread[threadId] ?? const <QueuedFollowUp>[];
      _byThread[threadId] = [...restored, ...existing];
      notifyListeners();
    } catch (_) {}
  }

  Future<void> add(String threadId, QueuedFollowUp item) async {
    _byThread.putIfAbsent(threadId, () => []).add(item);
    notifyListeners();
    await _persist(threadId);
  }

  Future<void> remove(String threadId, String itemId) async {
    final list = _byThread[threadId];
    if (list == null) return;
    final before = list.length;
    list.removeWhere((e) => e.id == itemId);
    if (list.length == before) return;
    if (list.isEmpty) _byThread.remove(threadId);
    notifyListeners();
    await _persist(threadId);
  }

  /// Moves an item by [delta] positions (negative = earlier).
  Future<void> move(String threadId, String itemId, int delta) async {
    final list = _byThread[threadId];
    if (list == null) return;
    final i = list.indexWhere((e) => e.id == itemId);
    if (i < 0) return;
    final j = (i + delta).clamp(0, list.length - 1);
    if (j == i) return;
    final item = list.removeAt(i);
    list.insert(j, item);
    notifyListeners();
    await _persist(threadId);
  }

  Future<void> clear(String threadId) async {
    if (_byThread.remove(threadId) == null) return;
    notifyListeners();
    await _persist(threadId);
  }

  /// Pops the head of the queue (FIFO).
  QueuedFollowUp? takeFirst(String threadId) {
    final list = _byThread[threadId];
    if (list == null || list.isEmpty) return null;
    final item = list.removeAt(0);
    if (list.isEmpty) _byThread.remove(threadId);
    notifyListeners();
    unawaited(_persist(threadId));
    return item;
  }

  Future<void> _persist(String threadId) async {
    try {
      final p = await SharedPreferences.getInstance();
      final list = _byThread[threadId] ?? const <QueuedFollowUp>[];
      final keep = [for (final e in list) if (e.persistable) e.toJson()];
      if (keep.isEmpty) {
        await p.remove(_itemsKey(threadId));
      } else {
        await p.setString(_itemsKey(threadId), jsonEncode(keep));
      }
    } catch (_) {}
  }
}
