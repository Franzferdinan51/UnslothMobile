import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'api_client.dart';
import 'app_state.dart';
import 'chat_attachments.dart';
import 'chat_options.dart';
import 'follow_up_queue.dart';
import 'models.dart';
import 'reply_notifier.dart';
import 'system_prompt.dart';
import 'video_frames.dart';

/// One live model turn for a chat thread.
///
/// The run lives in [ChatRuns] (owned by [AppState]) instead of a page's
/// State, so leaving the chat — going back to the list, switching tabs,
/// locking the phone — does not stop the reply. The thread page attaches to
/// the run to watch it; the chat list shows it under "Working now".
class ChatRun extends ChangeNotifier with WidgetsBindingObserver {
  ChatRun({
    required this.app,
    required this.api,
    required this.thread,
    required this.messages,
    required this.opts,
    required this.assistant,
    this.active,
    this.external,
  });

  final AppState app;
  final StudioApi api;
  ChatThread thread;
  final List<ChatMessage> messages;
  final ChatOptions opts;
  final ChatMessage assistant;
  final ModelInfo? active;
  final ExternalModel? external;

  bool sending = false;
  bool stopRequested = false;

  /// True once the user pressed Stop on this run (so a waiting queue must not
  /// auto-start the next message).
  bool userStopped = false;
  bool resumePending = false;
  bool pausedNote = false;
  String? error;
  DateTime? startedAt;

  /// Usage from Studio's final `usage` chunk (stream_options.include_usage).
  /// These describe the *current* assistant round — reset after every
  /// `tool_round_end` so a tool round's wall time never drags the rate down.
  int? promptTokens;
  int? completionTokens;
  DateTime? _firstTokenAt;
  DateTime? _lastDeltaAt;
  DateTime? _finishedAt;
  int _outChars = 0;

  /// Engine timings Studio put on the final chunk (`predicted_per_second`),
  /// i.e. the model's own decode speed — the figure LM Studio shows.
  double? engineTokS;
  int? predictedN;

  static const _charsPerToken = 4;

  /// Output speed in tokens per second for the current round: the engine's
  /// reported rate when Studio sent timings, else tokens over the round's
  /// first-token→finish span (chars/4 live estimate before usage arrives).
  double? get tokS {
    final engine = engineTokS;
    if (engine != null && engine > 0) return engine;
    final start = _firstTokenAt ?? startedAt;
    if (start == null) return null;
    // The generation really ends at the last streamed token: a tool call's
    // execution time (which can be many seconds) must not count against it.
    // If everything arrived in one burst the token span is too short to be a
    // decode window, so fall back to the finish time.
    final finished = _finishedAt;
    final last = _lastDeltaAt;
    final DateTime end;
    if (finished == null) {
      end = DateTime.now();
    } else if (last != null && last.difference(start).inMilliseconds >= 100) {
      end = last;
    } else {
      end = finished;
    }
    final secs = end.difference(start).inMilliseconds / 1000.0;
    if (secs <= 0.05) return null;
    final exact = completionTokens;
    final tokens = (_finishedAt != null && exact != null && exact > 0)
        ? exact.toDouble()
        : _outChars / _charsPerToken;
    if (tokens < 1) return null;
    return tokens / secs;
  }

  /// Locks this round's speed + token count onto [m] (called at a tool-round
  /// boundary and at the end of the run).
  void _finishRound(ChatMessage m) {
    _finishedAt ??= DateTime.now();
    final rate = tokS;
    if (rate != null) m.tokS = rate;
    final exact = predictedN ?? completionTokens;
    if (exact != null && exact > 0) m.outTokens = exact;
  }

  /// Fresh counters for the next assistant round.
  void _resetRoundMetrics() {
    _firstTokenAt = null;
    _lastDeltaAt = null;
    _finishedAt = null;
    _outChars = 0;
    promptTokens = null;
    completionTokens = null;
    engineTokS = null;
    predictedN = null;
  }

  String? _cancelId;
  StreamSubscription<MapEntry<String, String>>? _sub;
  Completer<void>? _done;
  Timer? _flushTimer;
  bool _flushScheduled = false;
  bool _appPaused = false;
  DateTime? _resumedAt;
  bool _observing = false;
  bool _disposed = false;
  final _random = Random();

  String get id => thread.id;
  String get modelLabel => external?.shortName ?? active?.shortName ?? '';

  /// True while this run still matters to the UI (streaming or paused after a
  /// screen-off drop).
  bool get alive => sending || resumePending;

  /// One plain-language line for the chat list: what the run is doing now.
  String get activity {
    if (resumePending) return 'Paused — the connection dropped';
    for (final m in messages.reversed) {
      if (m.role != 'assistant') continue;
      final awaiting = m.tools.where((t) => t['awaiting'] == true).toList();
      if (awaiting.isNotEmpty) return 'Waiting for approval · ${awaiting.last['name']}';
      final status = m.statusText ?? '';
      if (status.trim().isNotEmpty) return status;
      final running = m.tools.where((t) => t['running'] == true).toList();
      if (running.isNotEmpty) return 'Running ${running.last['name']}…';
      if (m.streaming) {
        final hasText = m.parts.any((p) => p.type == 'text' && p.text.trim().isNotEmpty);
        return hasText ? 'Writing…' : 'Thinking…';
      }
    }
    return 'Working…';
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    if (_observing) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _observing = false;
    }
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appPaused = false;
      _resumedAt = DateTime.now();
      if (resumePending) {
        resumePending = false;
        _notify();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_disposed) unawaited(continueInterrupted());
        });
      }
    } else {
      _appPaused = true;
    }
  }

  /// True when the transport error lines up with the screen going off.
  bool _droppedWhileAsleep() {
    if (_appPaused) return true;
    final r = _resumedAt;
    return r != null && DateTime.now().difference(r) < const Duration(seconds: 4);
  }

  void _keepAwake(bool on) {
    // Best effort: keeps the screen (and the SSE socket) alive while a reply
    // streams so locking the phone no longer kills the answer.
    try {
      final f = on ? WakelockPlus.enable() : WakelockPlus.disable();
      unawaited(f.then<void>((_) {}, onError: (_) {}));
    } catch (_) {}
  }

  String _id([int len = 8]) {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(len, (_) => chars[_random.nextInt(chars.length)]).join();
  }

  void _appendPart(ChatMessage m, String type, String delta) {
    final i = m.parts.indexWhere((p) => p.type == type);
    if (i == -1) {
      m.parts.add(ChatPart(type, delta));
    } else {
      m.parts[i].text += delta;
    }
  }

  Map<String, dynamic> _safeMap(String raw) {
    try {
      final j = jsonDecode(raw);
      return j is Map ? Map<String, dynamic>.from(j) : {};
    } catch (_) {
      return {};
    }
  }

  String _toolCallNames(String raw) {
    final names = <String>{};
    try {
      final j = jsonDecode(raw);
      if (j is List) {
        for (final e in j) {
          if (e is Map) {
            final f = e['function'];
            final n = (f is Map ? f['name'] : null) ?? e['name'];
            if (n != null && n.toString().isNotEmpty) names.add(n.toString());
          }
        }
      }
    } catch (_) {}
    return names.join(', ');
  }

  /// Streams deliver ~100 deltas a second; repainting on every one saturated
  /// the UI thread and froze long replies. Coalesce into ~12 frames/second.
  void _scheduleFlush() {
    if (_flushScheduled) return;
    _flushScheduled = true;
    _flushTimer = Timer(const Duration(milliseconds: 80), () {
      _flushScheduled = false;
      _notify();
    });
  }

  /// Starts streaming the assistant turn.
  Future<void> start() async {
    sending = true;
    stopRequested = false;
    resumePending = false;
    pausedNote = false;
    error = null;
    _notify();
    if (!_observing) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _observing = true;
      } catch (_) {}
    }
    await _begin();
  }

  /// Picks a dropped reply back up: the unfinished assistant turn is replaced
  /// and the model is asked again from the same history.
  Future<void> continueInterrupted() async {
    if (sending || _disposed) return;
    if (messages.isEmpty) return;
    resumePending = false;
    pausedNote = false;
    error = null;
    stopRequested = false;
    if (messages.last.role == 'assistant') messages.removeLast();
    messages.add(ChatMessage(id: 'a${_id()}', role: 'assistant', parts: [], streaming: true));
    sending = true;
    _notify();
    if (!_observing) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _observing = true;
      } catch (_) {}
    }
    await _begin();
  }

  Future<void> _begin() async {
    var cur = messages.last;
    resumePending = false;
    pausedNote = false;
    _keepAwake(true);
    startedAt = DateTime.now();
    _resetRoundMetrics();
    _notify();
    // Never end the request history on an assistant turn: Studio forwards it
    // as an assistant prefill, which engines like LM Studio's Splash reject
    // ("does not support assistant response prefill/continuation"). End on the
    // last user message instead.
    var cut = messages.indexOf(cur);
    if (cut < 0) cut = messages.length - 1;
    while (cut > 0 && messages[cut - 1].role != 'user') {
      cut--;
    }
    final history = messages.sublist(0, cut < 0 ? 0 : cut);
    // Carry every message's full content: plain text messages as a string,
    // messages with photos / files / audio / video as multimodal parts via
    // ChatMessage.inferenceContent() (image_url data URLs, inline text for
    // text files, input_document / input_audio parts). Dropping media here is
    // what made the model say it saw no attachment.
    final payload = <Map<String, dynamic>>[];
    final videoAsFrames = external != null;
    for (final m in history) {
      final content = await _contentForMessage(m, videoAsFrames: videoAsFrames);
      if (content is String) {
        if (content.trim().isEmpty) continue;
      } else if (content is List) {
        if (content.isEmpty) continue;
      }
      payload.add({'role': m.role, 'content': content});
    }
    Object? streamErr;

    void handle(MapEntry<String, String> ev) {
      if (stopRequested) return;
      switch (ev.key) {
        case 'reasoning':
          _noteOutput(ev.value);
          _appendPart(cur, 'reasoning', ev.value);
        case 'text':
          _noteOutput(ev.value);
          _appendPart(cur, 'text', ev.value);
        case 'usage':
          try {
            final j = jsonDecode(ev.value);
            if (j is Map) {
              final u = j['usage'] is Map ? j['usage'] as Map : j;
              final ct = u['completion_tokens'];
              final pt = u['prompt_tokens'];
              if (ct is num && ct > 0) completionTokens = ct.toInt();
              if (pt is num && pt > 0) promptTokens = pt.toInt();
              final tm = j['timings'];
              if (tm is Map) {
                final pps = tm['predicted_per_second'];
                if (pps is num && pps > 0) engineTokS = pps.toDouble();
                final pn = tm['predicted_n'];
                if (pn is num && pn > 0) predictedN = pn.toInt();
              }
            }
          } catch (_) {}
        case 'tool_status':
          cur.statusText = ev.value;
        case 'tool_call':
          final names = _toolCallNames(ev.value);
          if (names.isNotEmpty && cur.tools.every((t) => (t['name'] ?? '') != names || t['running'] != true)) {
            cur.tools.add({'name': names, 'args': '', 'result': '', 'running': true});
          }
        case 'tool_start':
          final j = _safeMap(ev.value);
          final name = (j['name'] ?? 'tool').toString();
          cur.statusText = null;
          final approvalId = (j['approval_id'] ?? '').toString();
          final awaiting = j['awaiting'] == true && approvalId.isNotEmpty;
          final pending = cur.tools.indexWhere(
              (t) => (t['running'] == true || t['awaiting'] == true) && (t['name'] == name || (t['name'] ?? '').toString().contains(name)) && (t['args'] ?? '') == '');
          final row = {
            'name': name,
            'args': (j['args'] ?? '').toString(),
            'result': '',
            'running': !awaiting,
            'awaiting': awaiting,
            'approval_id': approvalId,
          };
          if (awaiting && app.autoAllowTools.contains(name)) {
            // The user already said "Always allow" for this tool: confirm
            // silently instead of stopping the run for another tap.
            row['awaiting'] = false;
            row['running'] = true;
            unawaited(_confirmSilently(approvalId));
          }
          if (pending >= 0) {
            cur.tools[pending] = row;
          } else {
            cur.tools.add(row);
          }
        case 'tool_end':
          final j = _safeMap(ev.value);
          final name = (j['name'] ?? 'tool').toString();
          cur.statusText = null;
          final i = cur.tools.indexWhere((t) => (t['running'] == true || t['awaiting'] == true) && t['name'] == name);
          if (i >= 0) {
            cur.tools[i]['result'] = (j['result'] ?? '').toString();
            cur.tools[i]['running'] = false;
            cur.tools[i]['awaiting'] = false;
          } else {
            cur.tools.add({'name': name, 'args': '', 'result': (j['result'] ?? '').toString(), 'running': false});
          }
        case 'tool_round_end':
          // Studio ran the tool(s); the next tokens open a fresh assistant turn.
          // This round's speed is locked on its own bubble first, then the
          // counters restart so tool time doesn't count against the next one.
          _finishRound(cur);
          cur.streaming = false;
          cur.statusText = null;
          final next = ChatMessage(id: 'a${_id()}', role: 'assistant', parts: [], streaming: true);
          cur = next;
          messages.add(next);
          _resetRoundMetrics();
          _notify();
        case 'server_error':
          // The server reported a failure inside the stream (the model engine
          // restarted, upstream returned an SSE error, ...). Retryable once
          // while no answer text has arrived.
          throw StudioApiException(ev.value, retryable: true);
      }
    }

    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final cancelId =
            'm${DateTime.now().microsecondsSinceEpoch}${Random().nextInt(1 << 32)}${attempt == 0 ? '' : 'r'}';
        _cancelId = cancelId;
        final done = Completer<void>();
        _done = done;
        streamErr = null;

        void finish() {
          if (!done.isCompleted) done.complete();
        }

        final stream = api.chatStream(
          messages: payload,
          model: active?.id ?? external?.model ?? 'default',
          external: external,
          temperature: opts.temperature,
          topP: opts.topP,
          maxTokens: opts.maxTokens,
          systemPrompt: composeSystemPrompt(opts.systemPrompt),
          thinking: opts.thinking,
          options: opts.toRequest(),
          cancelId: cancelId,
        );
        _sub = stream.listen(
          (ev) {
            try {
              handle(ev);
            } catch (e) {
              streamErr ??= e;
            }
            _scheduleFlush();
          },
          onError: (Object e) {
            streamErr ??= e;
            finish();
          },
          onDone: finish,
          cancelOnError: true,
        );
        await done.future;
        _sub = null;
        if (streamErr == null) break;
        final err = streamErr!;
        final transportDrop = err is StudioApiException && err.transport;
        final streamFailed = err is StudioApiException && err.retryable;
        final noTextYet = cur.parts.every((p) => p.type != 'text');
        if (attempt == 0 && (transportDrop || streamFailed) && noTextYet && !stopRequested) {
          // The link dropped, or the server reported a mid-stream failure such
          // as its model engine restarting, before any answer text arrived:
          // one silent retry.
          cur.parts.clear();
          cur.tools.clear();
          _resetRoundMetrics();
          cur.statusText = transportDrop ? 'Connection dropped — retrying…' : 'Reply interrupted — retrying…';
          cur.streaming = true;
          _scheduleFlush();
          continue;
        }
        throw err;
      }
      cur.streaming = false;
      cur.statusText = null;
      if (stopRequested) {
        for (final m in messages) {
          for (final t in m.tools) {
            if (t['awaiting'] == true || t['running'] == true) {
              t['awaiting'] = false;
              t['running'] = false;
              if ((t['result'] ?? '').toString().isEmpty) t['result'] = 'Stopped.';
            }
          }
        }
      }
      if (stopRequested && cur.parts.every((p) => p.type != 'text')) {
        cur.parts.add(ChatPart('text', '_(stopped)_'));
      }
      if (cur.parts.isEmpty && cur.tools.isEmpty) {
        if (messages.length > 1 && identical(messages.last, cur)) {
          messages.remove(cur);
        } else {
          cur.parts.add(ChatPart('text', stopRequested ? '(stopped)' : '(empty response)'));
        }
      }
    } catch (e) {
      cur.streaming = false;
      cur.statusText = null;
      final dropped = e is StudioApiException && e.transport;
      if (dropped && !stopRequested && _droppedWhileAsleep()) {
        // The phone slept mid-reply and the socket died with it. Keep the
        // conversation, hide the scary error and continue on return.
        if (cur.parts.isEmpty && cur.tools.isEmpty && messages.length > 1) messages.remove(cur);
        error = null;
        resumePending = true;
        pausedNote = true;
        _notify();
        // Android/iOS often deliver the socket error *after* the resumed
        // lifecycle event, so the resume callback has already run. Pick the
        // reply up here shortly after waking if we're in front again.
        Future.delayed(const Duration(milliseconds: 1500), () {
          if (_disposed || !resumePending || _appPaused) return;
          unawaited(continueInterrupted());
        });
      } else {
        if (cur.parts.isEmpty && cur.tools.isEmpty && messages.length > 1) messages.remove(cur);
        if (!stopRequested) error = e is StudioApiException ? e.message : e.toString();
        _notify();
      }
    } finally {
      _sub = null;
      _cancelId = null;
      _done = null;
      startedAt = null;
      _keepAwake(false);
      if (_observing) {
        try {
          WidgetsBinding.instance.removeObserver(this);
        } catch (_) {}
        _observing = false;
      }
      _finishRound(cur);
      // Save whatever the turn produced — including a partial or failed reply.
      await _persist();
      sending = false;
      if (!resumePending) stopRequested = false;
      _notify();
    }
  }

  /// Counts streamed output so a live tok/s can be shown before the run ends.
  void _noteOutput(String delta) {
    if (delta.isEmpty) return;
    final now = DateTime.now();
    _firstTokenAt ??= now;
    _lastDeltaAt = now;
    _outChars += delta.length;
  }

  /// Confirms a paused tool call without UI, for tools on the always-allow list.
  Future<void> _confirmSilently(String approvalId) async {
    try {
      await api.confirmToolCall(approvalId: approvalId, allow: true);
    } catch (_) {}
  }

  /// Answers Studio's Allow/Deny prompt for a paused tool call.
  Future<void> decideTool(Map<String, dynamic> row, bool allow, {bool always = false}) async {
    final id = (row['approval_id'] ?? '').toString();
    if (id.isEmpty) return;
    if (always && allow) {
      await app.autoAllowTool((row['name'] ?? '').toString());
    }
    row['awaiting'] = false;
    row['running'] = true;
    _notify();
    try {
      await api.confirmToolCall(approvalId: id, allow: allow);
    } catch (e) {
      row['running'] = false;
      row['result'] = e is StudioApiException ? e.message : e.toString();
    }
    _notify();
  }

  /// Archives the conversation on this device. Never touches the network.
  Future<void> _persistLocal() async {
    if (messages.isEmpty) return;
    try {
      thread.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await app.chatStore.save(thread, messages);
    } catch (_) {}
  }

  /// Archives locally first, then mirrors to Studio on a best-effort basis.
  /// A failed sync must never cost the user the conversation.
  Future<void> _persist() async {
    await _persistLocal();
    try {
      await api.saveThread(thread);
      await api.syncMessages(thread.id, messages);
    } catch (_) {
      // Server copy only; the local archive already holds this chat.
    }
  }

  /// Stops the run: the server generation is cancelled and the partial reply
  /// is kept.
  void stop() {
    if (!alive) return;
    stopRequested = true;
    userStopped = true;
    resumePending = false;
    pausedNote = false;
    final id = _cancelId;
    if (id != null) {
      api.cancelGeneration(id).catchError((_) {});
    }
    _sub?.cancel();
    _sub = null;
    final d = _done;
    if (d != null && !d.isCompleted) d.complete();
    _notify();
  }
}

/// Owns every live [ChatRun] for the app. Lives on [AppState] so runs survive
/// page navigation and the chat list can show what is working.
class ChatRuns extends ChangeNotifier {
  ChatRuns({this.queue, this.alerts}) {
    alerts?.addListener(_onAlertsChanged);
    _wasForeground = alerts?.foreground ?? true;
  }

  /// The per-chat follow-up queues. When a run ends on its own, the next
  /// queued message is sent automatically — even if the chat page is closed.
  final FollowUpQueue? queue;

  /// Reply alerts (background "reply ready" + ongoing "generating" notices).
  final ReplyAlerts? alerts;
  bool _wasForeground = true;

  /// The app went to the background while a reply is streaming → put up the
  /// ongoing notice; came back → drop it.
  void _onAlertsChanged() {
    final a = alerts;
    if (a == null) return;
    final fg = a.foreground;
    if (fg == _wasForeground) return;
    _wasForeground = fg;
    if (fg) {
      a.clearRunning();
      return;
    }
    final live = activeRuns;
    if (live.isNotEmpty) a.runStarted(live.first.id, live.first.thread.title);
  }

  final Map<String, ChatRun> _runs = {};
  final Map<String, String> _lastError = {};

  /// Runs that are streaming or paused, newest first.
  List<ChatRun> get activeRuns {
    final list = _runs.values.toList();
    list.sort((a, b) => (b.startedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
        .compareTo(a.startedAt ?? DateTime.fromMillisecondsSinceEpoch(0)));
    return list;
  }

  int get activeCount => _runs.length;
  bool isWorking(String threadId) => _runs.containsKey(threadId);
  ChatRun? runFor(String threadId) => _runs[threadId];

  /// Error from the last run of [threadId] (shown when a run failed while the
  /// thread page wasn't open).
  String? errorFor(String threadId) => _lastError[threadId];

  void clearError(String threadId) {
    if (_lastError.remove(threadId) != null) notifyListeners();
  }

  ChatRun start({
    required AppState app,
    required StudioApi api,
    required ChatThread thread,
    required List<ChatMessage> messages,
    required ChatOptions opts,
    required ChatMessage assistant,
    ModelInfo? active,
    ExternalModel? external,
  }) {
    final existing = _runs[thread.id];
    if (existing != null && !identical(existing.messages, messages)) existing.stop();
    _lastError.remove(thread.id);
    final run = ChatRun(
      app: app,
      api: api,
      thread: thread,
      messages: messages,
      opts: opts,
      assistant: assistant,
      active: active,
      external: external,
    );
    _runs[thread.id] = run;
    run.addListener(() => _onRun(run));
    alerts?.runStarted(thread.id, thread.title);
    notifyListeners();
    unawaited(run.start());
    return run;
  }

  void _onRun(ChatRun run) {
    if (!run.alive) {
      final err = run.error;
      if (err != null && err.trim().isNotEmpty) _lastError[run.id] = err;
      final wasCurrent = identical(_runs[run.id], run);
      if (wasCurrent) _runs.remove(run.id);
      notifyListeners();
      var continued = false;
      if (wasCurrent) continued = _advance(run);
      if (wasCurrent && !continued) {
        alerts?.runFinished(
          threadId: run.id,
          title: run.thread.title,
          preview: run.assistant.text,
          failed: err != null && err.trim().isNotEmpty,
          stopped: run.userStopped,
        );
      }
      return;
    }
    notifyListeners();
  }

  /// Sends the next queued follow-up for this chat after a clean finish.
  /// A stopped, failed or paused run leaves the queue waiting for the user.
  /// Returns true when another run was started.
  bool _advance(ChatRun run) {
    final q = queue;
    if (q == null) return false;
    if (run.error != null || run.userStopped || run.resumePending) return false;
    if (_runs.containsKey(run.id)) return false;
    final next = q.takeFirst(run.id);
    if (next == null) return false;
    final parts = next.parts.isNotEmpty ? next.parts : [ChatPart('text', next.text)];
    final msgs = run.messages;
    final now = DateTime.now().microsecondsSinceEpoch;
    msgs.add(ChatMessage(
      id: 'u$now',
      role: 'user',
      parts: parts,
      attachments: next.attachments,
    ));
    final assistant =
        ChatMessage(id: 'a${now + 1}', role: 'assistant', parts: [], streaming: true);
    msgs.add(assistant);
    unawaited(run.app.chatStore.save(run.thread, msgs).catchError((_) {}));
    start(
      app: run.app,
      api: run.api,
      thread: run.thread,
      messages: msgs,
      opts: run.opts,
      assistant: assistant,
      active: run.active,
      external: run.external,
    );
    return true;
  }

  void stop(String threadId) => _runs[threadId]?.stop();
}


/// Content for one message. When the chat targets a provider-served model
/// ([videoAsFrames]) a video attachment is converted into sampled still
/// frames: OpenAI-compatible backends (LM Studio and the like, behind
/// Studio's external provider) answer a `video_url` part with
/// "Invalid 'content': 'content' objects must have a 'type' field that is
/// either 'text' or 'image_url'". A vision model can still watch the clip as
/// frames. Studio's own local engines keep the real `video_url` part.
Future<dynamic> _contentForMessage(ChatMessage m, {required bool videoAsFrames}) async {
  final hasVideo = m.parts.any((p) => p.type == 'video_url' && p.text.isNotEmpty);
  if (!videoAsFrames || !hasVideo) return m.inferenceContent();
  final txt = m.text.trim();
  final out = <Map<String, dynamic>>[];
  if (txt.isNotEmpty) out.add({'type': 'text', 'text': txt});
  for (final p in m.parts.where((p) => p.isMedia && p.text.isNotEmpty)) {
    if (p.type != 'video_url') {
      out.addAll(ChatMessage.inferencePartsFor(p));
      continue;
    }
    out.addAll(await _videoFrameParts(p));
  }
  if (out.length == 1 && txt.isNotEmpty) return txt;
  return out;
}

Uint8List? _decodeDataUrl(String s) {
  if (!s.startsWith('data:')) return null;
  final i = s.indexOf(',');
  if (i < 0) return null;
  try {
    return base64Decode(s.substring(i + 1));
  } catch (_) {
    return null;
  }
}

/// A video part as model-readable content: a caption line naming the clip
/// plus up to six JPEG frames as `image_url` data URLs. If the clip cannot be
/// decoded here, a text note says so instead of sending a part the server
/// would reject.
Future<List<Map<String, dynamic>>> _videoFrameParts(ChatPart p) async {
  final label = p.name ?? 'clip';
  final size = p.sizeBytes == null ? '' : ' · ${formatAttachmentSize(p.sizeBytes!)}';
  final bytes = _decodeDataUrl(p.text);
  if (bytes != null) {
    final vf = await videoFrameExtractor(bytes, mime: p.mime, name: p.name);
    if (vf != null && vf.frames.isNotEmpty) {
      final secs = vf.duration.inMilliseconds / 1000;
      final dur = secs > 0 ? ' · ${secs.toStringAsFixed(1)}s' : '';
      return [
        {
          'type': 'text',
          'text': '[Video: $label$size$dur — ${vf.frames.length} frames sampled evenly through the clip]',
        },
        for (final f in vf.frames)
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/jpeg;base64,${base64Encode(f)}'},
          },
      ];
    }
  }
  return [
    {
      'type': 'text',
      'text': '[Attached video: $label$size — it could not be decoded into frames on this device, so it was not sent. Tell the user.]',
    }
  ];
}
