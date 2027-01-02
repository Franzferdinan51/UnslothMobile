import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/chat_options.dart';
import '../core/chat_attachments.dart';
import '../core/app_state.dart';
import '../core/chat_run.dart';
import '../core/chat_store.dart';
import '../core/follow_up_queue.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/chat_attachments_ui.dart';
import '../widgets/follow_up_queue_bar.dart';
import '../widgets/genui.dart';
import 'glass.dart';
import '../widgets/model_picker.dart';
import 'chat_tools_sheet.dart';

class ChatThreadPage extends StatefulWidget {
  final ChatThread? thread;
  const ChatThreadPage({super.key, this.thread});

  @override
  State<ChatThreadPage> createState() => _ChatThreadPageState();
}

class _ChatThreadPageState extends State<ChatThreadPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _random = Random();

  ChatThread? _thread;
  List<ChatMessage> _messages = [];
  ChatStore? _store;
  ModelInfo? _active;
  /// Set when the chat targets a model served by an external provider
  /// (OpenRouter, OpenAI, a Custom / LM Studio endpoint…). Such models are
  /// never loaded on this host — Studio forwards the request to the provider.
  ExternalModel? _external;
  bool _loading = true;
  bool _sending = false;
  bool _picking = false;
  final List<PendingAttachment> _pending = [];
  String? _error;
  bool _pausedNote = false;
  Timer? _draftTimer;
  bool _showJump = false;

  /// The live run for this chat (owned by AppState.runs), if any. The run owns
  /// the stream, the messages and the wake lock, so leaving the page no longer
  /// stops the reply.
  ChatRun? _run;

  // Per-chat Studio options: thinking, tools, MCP, knowledge, sampling.
  ChatOptions _opts = ChatOptions(temperature: 0.6, topP: 0.95);

  bool get _hasAwaitingTool => _messages.any((m) => m.tools.any((t) => t['awaiting'] == true));
  bool get _hasModel => _external != null || _active != null;
  String get _modelLabel => _external?.shortName ?? _active?.shortName ?? '';
  String get _threadModelId => _external?.threadModelId ?? _active?.id ?? '';

  @override
  void initState() {
    super.initState();
    _thread = widget.thread;
    _input.addListener(_onDraftChanged);
    _scroll.addListener(_onScroll);
    _restoreDraft();
    _restoreOpts();
    _load();
  }

  // ---- Chat options (tools, MCP, sampling) persist per chat ----------------

  String get _optsKey => 'unsloth.opts.${_thread?.id ?? 'new'}';

  Future<void> _restoreOpts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_optsKey) ??
          (_thread == null ? prefs.getString('unsloth.opts.last') : null);
      if (raw == null || raw.isEmpty) return;
      final j = jsonDecode(raw);
      if (j is! Map) return;
      final o = ChatOptions.fromJson(Map<String, dynamic>.from(j));
      if (!mounted) return;
      setState(() => _opts = o);
    } catch (_) {}
  }

  Future<void> _saveOpts(ChatOptions o) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final j = jsonEncode(o.toJson());
      await prefs.setString(_optsKey, j);
      // New chats start from the last saved setup so an enabled MCP server or
      // tool does not have to be switched on again for every conversation.
      if (_thread == null) await prefs.setString('unsloth.opts.last', j);
    } catch (_) {}
  }

  // ---- Drafts (per chat, survives the app being killed) --------------------

  String get _draftKey => 'unsloth.draft.${_thread?.id ?? 'new'}';

  Future<void> _restoreDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final d = prefs.getString(_draftKey);
      if (d != null && d.isNotEmpty && _input.text.isEmpty && mounted) {
        _input.text = d;
        _input.selection = TextSelection.collapsed(offset: d.length);
        setState(() {});
      }
    } catch (_) {}
  }

  void _onDraftChanged() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 400), () async {
      if (!mounted) return;
      try {
        final prefs = await SharedPreferences.getInstance();
        final t = _input.text;
        if (t.trim().isEmpty) {
          await prefs.remove(_draftKey);
        } else {
          await prefs.setString(_draftKey, t);
        }
      } catch (_) {}
    });
  }

  static String _clock(Duration d) {
    final m = d.inMinutes;
    final sec = d.inSeconds % 60;
    return '$m:${sec.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _run?.removeListener(_onRunChanged);
    _draftTimer?.cancel();
    _input.removeListener(_onDraftChanged);
    _scroll.removeListener(_onScroll);
    unawaited(_persistLocal()); // leaving mid-reply must not lose the chat
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Attaches the page to a live run so its messages update in place.
  void _attachRun(ChatRun? run) {
    _run?.removeListener(_onRunChanged);
    _run = run;
    if (run == null) return;
    run.addListener(_onRunChanged);
    _onRunChanged();
  }

  void _onRunChanged() {
    final r = _run;
    if (r == null || !mounted) return;
    if (!r.alive && _thread != null) {
      // A queued follow-up was auto-sent when this run finished: follow the
      // new run instead of detaching.
      final next = context.read<AppState>().runs.runFor(_thread!.id);
      if (next != null && !identical(next, r)) {
        _attachRun(next);
        return;
      }
    }
    setState(() {
      _messages = r.messages;
      _sending = r.sending;
      _pausedNote = r.pausedNote || r.resumePending;
      if (r.error != null) {
        _error = r.error;
      } else if (r.alive) {
        _error = null;
      }
    });
    _stickBottom();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    _store = app.chatStore;
    unawaited(app.followUpQueue.loadMode());
    if (_thread != null) unawaited(app.followUpQueue.load(_thread!.id));
    // Archived messages are readable even with no server connection.
    final localMsgs = _thread == null ? <ChatMessage>[] : await _store!.messages(_thread!.id);
    if (!mounted) return;
    // A reply that is still running (or paused after a screen-off drop) lives
    // in AppState.runs: attach to it instead of the stale local copy.
    final live = _thread == null ? null : app.runs.runFor(_thread!.id);
    if (live != null) {
      setState(() {
        _thread = live.thread;
        _messages = live.messages;
        _active = live.active;
        _external = live.external;
        _loading = false;
        _error = null;
      });
      _attachRun(live);
      _jumpToBottom();
      return;
    }
    final api = app.api;
    if (api == null) {
      setState(() {
        _messages = localMsgs;
        _loading = false;
        _error = localMsgs.isEmpty ? 'Not connected' : null;
      });
      return;
    }
    try {
      final models = await api.models();
      var providers = <StudioProvider>[];
      try {
        providers = await api.providers();
      } catch (_) {}
      var msgs = localMsgs;
      if (msgs.isEmpty && _thread != null) {
        // Nothing archived on this device yet (e.g. a chat from another
        // device): pull the server copy, then archive it locally.
        try {
          msgs = await api.messages(_thread!.id);
          if (msgs.isNotEmpty) unawaited(_store!.save(_thread!, msgs));
        } catch (_) {}
      }
      final loaded = models.where((m) => m.loaded).toList();
      // A thread keeps pointing at the model it used: a local id, or Studio's
      // synthetic external::<providerId>::<model> for provider-served models.
      final tid = _thread?.modelId ?? '';
      ExternalModel? ext;
      ModelInfo? active;
      final parsed = ExternalModel.tryParse(tid);
      if (parsed != null) {
        final p = providers.where((p) => p.id == parsed.providerId).firstOrNull;
        ext = p == null ? parsed : parsed.withProvider(p);
      } else if (tid.isNotEmpty) {
        active = models.where((m) => m.id == tid).firstOrNull;
      }
      // A brand-new chat starts on the model the user last picked.
      if (_thread == null && ext == null && active == null) {
        final last = app.lastModelId;
        final lp = ExternalModel.tryParse(last);
        if (lp != null) {
          final p = providers.where((p) => p.id == lp.providerId).firstOrNull;
          ext = p == null ? lp : lp.withProvider(p);
        } else if (last.isNotEmpty) {
          active = models.where((m) => m.id == last).firstOrNull;
        }
      }
      if (ext == null) active ??= (loaded.isEmpty ? null : loaded.first);
      if (!mounted) return;
      setState(() {
        _messages = msgs;
        _external = ext;
        _active = ext == null ? active : null;
        _loading = false;
        _error = null;
      });
      _jumpToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (localMsgs.isNotEmpty) {
          _messages = localMsgs;
          _error = null; // offline read of the archived chat
        } else {
          _error = e.toString();
        }
      });
    }
  }

  /// Shows the "jump to latest" button once the user has scrolled up a bit.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final away = pos.maxScrollExtent - pos.pixels > 240;
    if (away != _showJump && mounted) setState(() => _showJump = away);
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent + 200,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  /// Keeps the transcript pinned to the bottom while a reply streams, but
  /// leaves the viewport alone if the user scrolled up to read.
  void _stickBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      if (pos.maxScrollExtent - pos.pixels > 200) return;
      _scroll.jumpTo(pos.maxScrollExtent);
    });
  }

  String _id([int len = 8]) {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(len, (_) => chars[_random.nextInt(chars.length)]).join();
  }

  Future<void> _pickModel() async {
    final c = await showModelPicker(
      context,
      currentId: _external?.threadModelId ?? _active?.id,
    );
    if (c == null || !mounted) return;
    setState(() {
      _external = c.external;
      _active = c.local;
    });
    context.read<AppState>().rememberModel(c.id);
  }

  Future<void> _openTools() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    final res = await showChatToolsSheet(context, initial: _opts, api: api);
    if (res != null && mounted) {
      setState(() => _opts = res);
      unawaited(_saveOpts(res));
    }
  }

  Future<void> _copyChatMarkdown() async {
    final b = StringBuffer('# ${_thread?.title ?? 'Chat'}\n\n');
    for (final m in _messages) {
      final t = m.text.trim();
      if (t.isEmpty) continue;
      b.writeln('**${m.isUser ? 'You' : 'Assistant'}**\n\n$t\n');
    }
    await Clipboard.setData(ClipboardData(text: b.toString()));
    if (mounted) toast(context, 'Chat copied as Markdown');
  }

  Future<void> _forkChat() async {
    final t = _thread;
    final api = context.read<AppState>().api;
    if (t == null || api == null) return;
    try {
      await api.forkThread(t.id);
      if (mounted) toast(context, 'Chat forked');
    } catch (e) {
      if (mounted) toast(context, 'Fork failed: $e');
    }
  }

  ChatRun _startRun(AppState app, StudioApi api, ChatMessage assistant) {
    final t = _ensureThread();
    app.runs.clearError(t.id);
    final run = app.runs.start(
      app: app,
      api: api,
      thread: t,
      messages: _messages,
      opts: _opts,
      assistant: assistant,
      active: _active,
      external: _external,
    );
    _attachRun(run);
    return run;
  }

  // ---- Attachments (photos, video, audio, documents) ------------------------

  Future<void> _openAttachSheet() async {
    if (_sending) return;
    final kind = await showStudioSheet<AttachmentKind>(
      context: context,
      scroll: true,
      builder: (ctx) {
        final scheme = ctx.colors;
        Widget tile(AttachmentKind k, String title, String sub, IconData icon) => ListTile(
              leading: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(11)),
                child: Icon(icon, size: 20, color: scheme.primary),
              ),
              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(sub, style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.6))),
              onTap: () => Navigator.pop(ctx, k),
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Align(alignment: Alignment.centerLeft, child: Text('Add to chat', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            ),
            tile(AttachmentKind.image, 'Photos', 'Images from your gallery', Icons.photo_outlined),
            tile(AttachmentKind.video, 'Videos', 'Clips from your gallery', Icons.video_library_outlined),
            tile(AttachmentKind.audio, 'Audio', 'Voice notes, recordings, music', Icons.graphic_eq_rounded),
            tile(AttachmentKind.document, 'Files', 'PDFs, documents, text and code', Icons.attach_file_rounded),
            const SizedBox(height: 6),
          ],
        );
      },
    );
    if (kind == null || !mounted) return;
    await _pickAttachments(kind);
  }

  Future<void> _pickAttachments(AttachmentKind source) async {
    if (_picking || _sending) return;
    final room = kMaxChatAttachments - _pending.length;
    if (room <= 0) {
      toast(context, 'Up to $kMaxChatAttachments attachments per message.');
      return;
    }
    final existing = _pending.fold<int>(0, (a, b) => a + b.size);
    setState(() => _picking = true);
    final res = await pickChatAttachments(source, room: room, existingBytes: existing);
    if (!mounted) return;
    setState(() {
      _picking = false;
      _pending.addAll(res.added);
    });
    if (res.skipped.isNotEmpty) toast(context, res.skipped.first);
  }

  void _removePending(String id) {
    setState(() => _pending.removeWhere((a) => a.id == id));
  }

  String get _queueKey => _thread?.id ?? 'new';

  Future<void> _send() async {
    final text = _input.text.trim();
    final pending = List<PendingAttachment>.of(_pending);
    if (text.isEmpty && pending.isEmpty) return;
    final app = context.read<AppState>();
    final q = app.followUpQueue;
    final live = _sending || (_run?.alive ?? false);
    if (live) {
      // A reply is streaming: Queue or Steer the draft instead of dropping it.
      await _followUp(steer: q.mode == FollowUpMode.steer);
      return;
    }
    if (!_hasModel) {
      toast(context, 'Pick a model first — tap the model chip');
      await _pickModel();
      return;
    }
    // Messages already waiting go first, in order: park this draft at the back
    // and start the head of the queue instead of jumping ahead of it.
    if (q.hasItems(_queueKey)) {
      await _enqueueDraft();
      await _runQueueNext();
      return;
    }
    final api = app.api!;
    // Best-effort upload of the original files so Studio's web UI and the
    // python tool can reach them; the inline parts carry the content anyway.
    final records = <Map<String, dynamic>>[for (final a in pending) a.toAttachmentRecord()];
    if (pending.isNotEmpty) {
      await Future.wait([
        for (var i = 0; i < pending.length; i++)
          api
              .uploadAttachmentOriginal(name: pending[i].name, bytes: pending[i].bytes, mime: pending[i].mime)
              .then((res) {
            final sha = (res['sha256'] ?? '').toString();
            if (sha.isNotEmpty) {
              records[i]['original'] = {
                'sha256': sha,
                if (res['sizeBytes'] != null) 'sizeBytes': res['sizeBytes'],
              };
            }
          }).catchError((_) {}),
      ]);
    }
    if (!mounted) return;
    final parts = <ChatPart>[
      if (text.isNotEmpty) ChatPart('text', text),
      for (final a in pending) a.toPart(),
    ];
    _input.clear();
    setState(() => _pending.clear());
    _startTurn(parts, records);
  }

  /// Appends a user turn + assistant placeholder to the thread and starts the
  /// run for it. Shared by Send, queue advance and Steer.
  void _startTurn(List<ChatPart> parts, List<Map<String, dynamic>> attachments) {
    final app = context.read<AppState>();
    final api = app.api!;
    setState(() {
      _sending = true;
      _error = null;
      _pausedNote = false;
      _messages.add(ChatMessage(id: 'u${_id()}', role: 'user', parts: parts, attachments: attachments));
      _messages.add(ChatMessage(id: 'a${_id()}', role: 'assistant', parts: [], streaming: true));
    });
    _jumpToBottom();
    unawaited(_persistLocal()); // the prompt is on disk before the model runs
    _startRun(app, api, _messages.last);
  }

  /// Turns the composer's current draft into a ready-to-send follow-up.
  Future<QueuedFollowUp?> _enqueueDraft() async {
    final text = _input.text.trim();
    final pending = List<PendingAttachment>.of(_pending);
    if (text.isEmpty && pending.isEmpty) return null;
    final item = QueuedFollowUp(
      id: 'q${_id()}',
      text: text,
      parts: <ChatPart>[
        if (text.isNotEmpty) ChatPart('text', text),
        for (final a in pending) a.toPart(),
      ],
      attachments: [for (final a in pending) a.toAttachmentRecord()],
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    _input.clear();
    setState(() => _pending.clear());
    await context.read<AppState>().followUpQueue.add(_queueKey, item);
    return item;
  }

  /// Sends the composer's draft while a reply is streaming — queued behind it
  /// or steered into it (stop the reply, send this now).
  Future<void> _followUp({required bool steer}) async {
    if (_input.text.trim().isEmpty && _pending.isEmpty) return;
    if (!_hasModel) {
      toast(context, 'Pick a model first — tap the model chip');
      await _pickModel();
      return;
    }
    final item = await _enqueueDraft();
    if (item == null || !mounted) return;
    if (!steer) {
      toast(context, 'Queued — sends when this reply finishes');
      return;
    }
    await context.read<AppState>().followUpQueue.remove(_queueKey, item.id);
    if (mounted) await _steerWith(item);
  }

  /// Stops the live reply (its partial text stays in the thread) and sends
  /// [item] right away.
  Future<void> _steerWith(QueuedFollowUp item) async {
    if (!_hasModel) {
      toast(context, 'Pick a model first — tap the model chip');
      await _pickModel();
      return;
    }
    final app = context.read<AppState>();
    final t = _thread;
    final r = _run ?? (t == null ? null : app.runs.runFor(t.id));
    if (r != null && r.alive) {
      r.stop();
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (r.alive && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    }
    if (!mounted) return;
    _run?.removeListener(_onRunChanged);
    _run = null;
    setState(() {
      _sending = false;
      _error = null;
      _pausedNote = false;
    });
    _startTurn(
      item.parts.isNotEmpty ? item.parts : [ChatPart('text', item.text)],
      item.attachments,
    );
  }

  Future<void> _steerQueued(QueuedFollowUp item) async {
    final q = context.read<AppState>().followUpQueue;
    await q.remove(_queueKey, item.id);
    if (mounted) await _steerWith(item);
  }

  Future<void> _runQueueNext() async {
    if (_sending || (_run?.alive ?? false)) return;
    if (!_hasModel) {
      toast(context, 'Pick a model first — tap the model chip');
      await _pickModel();
      return;
    }
    final next = context.read<AppState>().followUpQueue.takeFirst(_queueKey);
    if (next == null) return;
    _startTurn(
      next.parts.isNotEmpty ? next.parts : [ChatPart('text', next.text)],
      next.attachments,
    );
  }

  Future<void> _editQueued(QueuedFollowUp item) async {
    final q = context.read<AppState>().followUpQueue;
    await q.remove(_queueKey, item.id);
    if (!mounted) return;
    _input.text = item.text;
    _input.selection = TextSelection.collapsed(offset: item.text.length);
    setState(() {});
  }

  Future<void> _removeQueued(QueuedFollowUp item) =>
      context.read<AppState>().followUpQueue.remove(_queueKey, item.id);

  Future<void> _moveQueued(QueuedFollowUp item, int delta) =>
      context.read<AppState>().followUpQueue.move(_queueKey, item.id, delta);

  Future<void> _clearQueue() => context.read<AppState>().followUpQueue.clear(_queueKey);

  Future<void> _toggleFollowUpMode() =>
      context.read<AppState>().followUpQueue.toggleMode();

  /// Re-run the last assistant turn (drops the previous answer first).
  Future<void> _regenerate() async {
    if (_sending || !_hasModel) return;
    if (_messages.length < 2 || _messages.last.role != 'assistant') return;
    final app = context.read<AppState>();
    final api = app.api!;
    final replaced = <String>[];
    setState(() {
      while (_messages.isNotEmpty && _messages.last.role == 'assistant') {
        replaced.add(_messages.removeLast().id);
      }
      _sending = true;
      _error = null;
      _messages.add(ChatMessage(id: 'a${_id()}', role: 'assistant', parts: [], streaming: true));
    });
    _jumpToBottom();
    unawaited(_syncDeleted(replaced));
    _startRun(app, api, _messages.last);
  }

  /// Picks an interrupted reply back up (called on app resume or by the
  /// "Continue reply" button). Same shape as regenerate: the unfinished
  /// assistant turn is replaced and the model is asked again.
  Future<void> _continueInterrupted() async {
    if (_sending) return;
    final live = _run;
    if (live != null && live.resumePending) {
      await live.continueInterrupted();
      return;
    }
    if (!_hasModel) return;
    final app = context.read<AppState>();
    final api = app.api;
    if (api == null || _messages.isEmpty) return;
    setState(() {
      _pausedNote = false;
      _error = null;
      _sending = true;
      while (_messages.isNotEmpty && _messages.last.role == 'assistant') {
        _messages.removeLast();
      }
      _messages.add(ChatMessage(id: 'a${_id()}', role: 'assistant', parts: [], streaming: true));
    });
    _jumpToBottom();
    _startRun(app, api, _messages.last);
  }

  /// Bottom sheet of actions for one message: copy, edit & resend, regenerate,
  /// delete. Editing and deleting also remove the server copy on the next sync.
  Future<void> _openMessageActions(int index) async {
    if (index < 0 || index >= _messages.length) return;
    final m = _messages[index];
    final busy = _sending || (_run?.alive ?? false);
    final isUser = m.isUser;
    final scheme = context.colors;
    final t = m.createdAt;
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final canRegen = !isUser && !busy && index == _messages.length - 1;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: scheme.surfaceContainerHigh,
      showDragHandle: true,
      builder: (ctx) => SingleChildScrollView(
        child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Row(
                children: [
                  Icon(isUser ? Icons.person_rounded : Icons.auto_awesome_rounded,
                      size: 16, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${isUser ? 'Your message' : 'Reply'} · $hh:$mm',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text('${m.text.length} chars',
                      style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5))),
                ],
              ),
            ),
            if (!isUser && m.tokS != null)
              ListTile(
                dense: true,
                leading: Icon(Icons.speed_rounded, size: 20,
                    color: scheme.onSurface.withValues(alpha: 0.6)),
                title: Text('Generation speed',
                    style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.75))),
                trailing: Text(
                  '${m.tokS!.toStringAsFixed(1)} tok/s'
                  '${m.outTokens != null && m.outTokens! > 0 ? ' · ${m.outTokens} tok' : ''}',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.75)),
                ),
              ),
            ListTile(
              dense: true,
              enabled: m.text.trim().isNotEmpty,
              leading: const Icon(Icons.copy_rounded, size: 20),
              title: const Text('Copy text'),
              onTap: () => Navigator.pop(ctx, 'copy'),
            ),
            if (isUser)
              ListTile(
                dense: true,
                enabled: !busy,
                leading: const Icon(Icons.edit_outlined, size: 20),
                title: const Text('Edit & resend'),
                subtitle: const Text('Removes this message and everything after it, then puts the text in the composer'),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
            if (!isUser)
              ListTile(
                dense: true,
                enabled: canRegen,
                leading: const Icon(Icons.refresh_rounded, size: 20),
                title: const Text('Regenerate reply'),
                subtitle: canRegen ? null : const Text('Only the latest reply can be regenerated'),
                onTap: () => Navigator.pop(ctx, 'regen'),
              ),
            ListTile(
              dense: true,
              enabled: !busy,
              leading: Icon(Icons.delete_outline_rounded, size: 20, color: StudioColors.danger),
              title: Text(
                isUser ? 'Delete message + its reply' : 'Delete reply',
                style: const TextStyle(color: StudioColors.danger),
              ),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
            const SizedBox(height: 6),
          ],
        ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'copy':
        await copyToClipboard(context, m.text);
      case 'edit':
        await _editUserMessage(index);
      case 'regen':
        await _regenerate();
      case 'delete':
        await _deleteMessage(index);
    }
  }

  /// Rewinds the chat to just before [index] and puts the user's text back in
  /// the composer so it can be changed and sent again.
  Future<void> _editUserMessage(int index) async {
    if (_sending || (_run?.alive ?? false)) return;
    if (index < 0 || index >= _messages.length) return;
    final m = _messages[index];
    if (!m.isUser) return;
    final removed = [for (final x in _messages.sublist(index)) x.id];
    final text = m.text;
    setState(() {
      _messages.removeRange(index, _messages.length);
    });
    _input.text = text;
    _input.selection = TextSelection.collapsed(offset: text.length);
    await _persistLocal();
    await _syncDeleted(removed);
    if (mounted) toast(context, 'Edit the message, then send to resend');
  }

  /// Deletes one message (a user message takes its reply with it).
  Future<void> _deleteMessage(int index) async {
    if (_sending || (_run?.alive ?? false)) return;
    if (index < 0 || index >= _messages.length) return;
    final m = _messages[index];
    final withReply = m.isUser && index + 1 < _messages.length && _messages[index + 1].isAssistant;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(withReply ? 'Delete message and its reply?' : 'Delete reply?'),
        content: const Text('This removes it from this chat on every device that syncs it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: StudioColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final removed = <String>[m.id, if (withReply) _messages[index + 1].id];
    setState(() {
      _messages.removeRange(index, index + removed.length);
    });
    await _persistLocal();
    await _syncDeleted(removed);
    if (mounted) toast(context, 'Deleted');
  }

  /// Mirrors deletions to Studio; the local archive is already updated.
  ///
  /// Studio only prunes rows on a sync that names them (`pruneMissing`), so a
  /// plain sync would leave deleted messages to reappear on the next load.
  Future<void> _syncDeleted(List<String> ids) async {
    final t = _thread;
    final api = context.read<AppState>().api;
    if (t == null || api == null || ids.isEmpty) return;
    try {
      await api.syncMessages(t.id, _messages, deletedIds: ids, pruneMissing: true);
    } catch (_) {
      // Offline: the local archive is the source of truth until the next sync.
    }
  }

  /// Answers Studio's Allow/Deny prompt for a paused tool call.
  Future<void> _decideTool(Map<String, dynamic> row, bool allow, {bool always = false}) async {
    final r = _run;
    if (r != null && identical(r.messages, _messages)) {
      await r.decideTool(row, allow, always: always);
      if (mounted) setState(() {});
      return;
    }
    final app = context.read<AppState>();
    final api = app.api;
    final id = (row['approval_id'] ?? '').toString();
    if (api == null || id.isEmpty) return;
    if (always && allow) {
      await app.autoAllowTool((row['name'] ?? '').toString());
    }
    setState(() {
      row['awaiting'] = false;
      row['running'] = true;
    });
    try {
      await api.confirmToolCall(approvalId: id, allow: allow);
    } catch (e) {
      if (mounted) {
        setState(() {
          row['running'] = false;
          row['result'] = e is StudioApiException ? e.message : e.toString();
        });
      }
    }
    if (mounted) setState(() {});
  }

  /// Creates the thread row for this chat the first time it is needed.
  ChatThread _ensureThread() {
    var t = _thread;
    if (t != null) return t;
    final first = _messages.firstWhere((m) => m.isUser, orElse: () => _messages.first);
    var title = first.text.replaceAll('\n', ' ').trim();
    if (title.isEmpty) title = chatMediaSummary(first.mediaParts);
    if (title.length > 46) title = '${title.substring(0, 44)}…';
    if (title.isEmpty) title = 'New Chat';
    t = ChatThread(
      id: '__LOCALID_${_id(8)}',
      title: title,
      modelId: _threadModelId,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _thread = t;
    unawaited(_saveOpts(_opts));
    return t;
  }

  /// Archives the conversation on this device. Never touches the network.
  Future<void> _persistLocal() async {
    if (_thread != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.containsKey('unsloth.draft.new')) await prefs.remove('unsloth.draft.new');
      } catch (_) {}
    }
    final store = _store;
    if (store == null || _messages.isEmpty) return;
    try {
      final t = _ensureThread();
      t.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await store.save(t, _messages);
    } catch (_) {}
  }

  void _stop() {
    _run?.stop();
    setState(() {
      _sending = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _thread?.title ?? 'New chat',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            Text(
              _hasModel ? _modelLabel : 'No model loaded',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _openTools,
            icon: Badge(
              // A quiet "tools are active" dot — Material's default Badge is
              // error-red, which reads as a warning instead of a state.
              isLabelVisible: _opts.hasTools,
              backgroundColor: scheme.primary,
              smallSize: 7,
              child: Icon(_opts.hasTools ? Icons.tune_rounded : Icons.tune_outlined),
            ),
            tooltip: _opts.hasTools ? 'Chat tools — on' : 'Chat tools — off',
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (v) {
              if (v == 'copy') _copyChatMarkdown();
              if (v == 'fork') _forkChat();
            },
            itemBuilder: (ctx) => const [
              PopupMenuItem(
                value: 'copy',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.copy_all_rounded, size: 20),
                  title: Text('Copy chat as Markdown'),
                ),
              ),
              PopupMenuItem(
                value: 'fork',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.call_split_rounded, size: 20),
                  title: Text('Fork chat'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_pausedNote && !_sending)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
              child: StudioCard(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                child: Row(
                  children: [
                    Icon(Icons.nightlight_round, size: 18, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'The screen went off and the connection dropped. The reply continues where you left off.',
                        style: TextStyle(fontSize: 12.5, height: 1.35),
                      ),
                    ),
                    TextButton(
                      onPressed: _continueInterrupted,
                      child: const Text('Continue'),
                    ),
                  ],
                ),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
              child: ErrorBox(_error!, onRetry: () => setState(() => _error = null)),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? _EmptyChat(
                        onPick: _pickModel,
                        onSuggestion: (text) {
                          _input.text = text;
                          _input.selection = TextSelection.collapsed(offset: text.length);
                          setState(() {});
                        },
                        modelName: _hasModel ? _modelLabel : null,
                        providerName: _external?.providerName,
                      )
                    : Stack(
                        children: [
                          ListView.builder(
                            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                            itemCount: _messages.length,
                            // Each bubble is its own layer: a streaming reply
                            // repaints only that bubble, not the whole list.
                            itemBuilder: (ctx, i) => RepaintBoundary(
                              child: _MessageBubble(
                              message: _messages[i],
                              showThinking: _opts.thinking,
                              suppressWait: _hasAwaitingTool,
                              onDecide: _decideTool,
                              onAlways: (row) => _decideTool(row, true, always: true),
                              onPrompt: (p) {
                                _input.text = p;
                                _input.selection = TextSelection.collapsed(offset: p.length);
                                setState(() {});
                              },
                              onMore: () => _openMessageActions(i),
                              onRegenerate: (!_sending && i == _messages.length - 1 && !_messages[i].isUser)
                                  ? _regenerate
                                  : null,
                              ),
                            ),
                          ),
                          Positioned(
                            right: 14,
                            bottom: 14,
                            child: AnimatedScale(
                              scale: _showJump ? 1 : 0,
                              duration: const Duration(milliseconds: 150),
                              curve: Curves.easeOut,
                              child: IgnorePointer(
                                ignoring: !_showJump,
                                child: Material(
                                  color: scheme.surfaceContainerHigh,
                                  elevation: 4,
                                  shape: const CircleBorder(),
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: _jumpToBottom,
                                    child: Padding(
                                      padding: const EdgeInsets.all(9),
                                      child: Icon(Icons.arrow_downward_rounded,
                                          size: 19, color: scheme.primary),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
          ),
          if (_opts.activeChips.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: SizedBox(
              height: 27,
              child: ListView.separated(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                itemCount: _opts.activeChips.length + 1,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (ctx, i) {
                  if (i == 0) {
                    return InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: _openTools,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.auto_awesome_rounded, size: 12, color: scheme.primary),
                            const SizedBox(width: 4),
                            Text(
                              '${_opts.activeChips.length} on',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface.withValues(alpha: 0.7),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  final c = _opts.activeChips[i - 1];
                  return InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: _openTools,
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: scheme.primary.withValues(alpha: 0.28)),
                      ),
                      child: Text(
                        c,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.primary),
                      ),
                    ),
                  );
                },
              ),
            ),
            ),
          ListenableBuilder(
            listenable: context.read<AppState>().followUpQueue,
            builder: (builderContext, _) {
              final queue = builderContext.read<AppState>().followUpQueue;
              final queued = queue.items(_queueKey);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (queued.isNotEmpty)
                    FollowUpQueueBar(
                      items: queued,
                      sending: _sending,
                      onSteer: (item) => _steerQueued(item),
                      onEdit: (item) => _editQueued(item),
                      onRemove: (item) => _removeQueued(item),
                      onMove: (item, delta) => _moveQueued(item, delta),
                      onRunNext: () => _runQueueNext(),
                      onClear: () => _clearQueue(),
                    ),
                  _Composer(
                    controller: _input,
                    sending: _sending,
                    workingLabel: (_run != null && _run!.sending && _run!.startedAt != null)
                        ? _clock(DateTime.now().difference(_run!.startedAt!))
                        : null,
                    followUpMode: queue.mode,
                    onToggleFollowUp: _toggleFollowUpMode,
                    modelName: _hasModel ? _modelLabel : null,
                    modelReady: _hasModel,
                    pending: _pending,
                    picking: _picking,
                    onAdd: _openAttachSheet,
                    onRemovePending: _removePending,
                    onPickModel: _pickModel,
                    onSend: _send,
                    onStop: _stop,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  final VoidCallback onPick;
  final ValueChanged<String>? onSuggestion;
  final String? modelName;
  final String? providerName;
  const _EmptyChat({required this.onPick, this.onSuggestion, this.modelName, this.providerName});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    const suggestions = [
      'Summarise this document in five bullet points',
      'Write a Python script that renames files by date',
      'Explain how LoRA fine-tuning works, simply',
    ];
    const icons = [
      Icons.lightbulb_outline_rounded,
      Icons.code_rounded,
      Icons.school_outlined,
    ];
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
      children: [
        const Center(child: StudioMark(size: 64)),
        const SizedBox(height: 18),
        Text(
          providerName != null ? 'Ask a provider model' : 'Ask a local model',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4),
        ),
        const SizedBox(height: 6),
        Text(
          providerName != null
              ? 'Chatting with $modelName served by $providerName — no loading needed.'
              : modelName == null
                  ? 'Pick a local model to load on your Studio server, or a provider model, then start typing.'
                  : 'Running on $modelName — everything stays on your machine.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.6)),
        ),
        const SizedBox(height: 18),
        Center(
          child: Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: onPick,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune_rounded, size: 16, color: scheme.primary),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        modelName ?? 'Pick a model',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, constraints) {
            final single = constraints.maxWidth < 340 || MediaQuery.sizeOf(context).height < 420;
            final cards = [
              for (var i = 0; i < suggestions.length; i++)
                _SuggestionCard(suggestion: suggestions[i], icon: icons[i], onPick: onSuggestion),
            ];
            if (single) {
              final children = <Widget>[];
              for (var i = 0; i < cards.length; i++) {
                if (i > 0) children.add(const SizedBox(height: 10));
                children.add(cards[i]);
              }
              return Column(children: children);
            }
            final cardWidth = (constraints.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [for (final c in cards) SizedBox(width: cardWidth, child: c)],
            );
          },
        ),
      ],
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  final String suggestion;
  final IconData icon;
  final ValueChanged<String>? onPick;
  const _SuggestionCard({required this.suggestion, required this.icon, this.onPick});

  /// Splits a suggestion into a short title and a muted description: the part
  /// before the first comma, or the first four words, with the rest as the
  /// description.
  static (String, String) _split(String s) {
    final comma = s.indexOf(',');
    if (comma > 0) {
      final rest = s.substring(comma + 1).trim();
      return (s.substring(0, comma).trim(), rest.isEmpty ? 'Tap to try this prompt' : rest);
    }
    final words = s.split(' ');
    if (words.length > 4) return (words.take(4).join(' '), words.skip(4).join(' '));
    return (s, 'Tap to try this prompt');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final (title, description) = _split(suggestion);
    return StudioCard(
      onTap: () => onPick?.call(suggestion),
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: scheme.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.3),
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: scheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final bool showThinking;
  final bool suppressWait;
  final VoidCallback? onRegenerate;
  final VoidCallback? onMore;
  final ValueChanged<String>? onPrompt;
  final Future<void> Function(Map<String, dynamic>, bool)? onDecide;
  final void Function(Map<String, dynamic>)? onAlways;
  const _MessageBubble({
    required this.message,
    this.showThinking = true,
    this.suppressWait = false,
    this.onRegenerate,
    this.onMore,
    this.onPrompt,
    this.onDecide,
    this.onAlways,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final isUser = message.isUser;

    if (isUser) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12, left: 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(22),
                  topRight: Radius.circular(22),
                  bottomLeft: Radius.circular(22),
                  bottomRight: Radius.circular(8),
                ),
                border: Border.all(color: scheme.primary.withValues(alpha: 0.30)),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.alphaBlend(Colors.white.withValues(alpha: context.isDark ? 0.14 : 0.30), scheme.primary.withValues(alpha: context.isDark ? 0.30 : 0.20)),
                    Color.alphaBlend(Colors.white.withValues(alpha: 0.02), scheme.primary.withValues(alpha: context.isDark ? 0.20 : 0.12)),
                  ],
                ),
                boxShadow: [
                  BoxShadow(color: scheme.primary.withValues(alpha: 0.18), blurRadius: 14, offset: const Offset(0, 5)),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.hasMedia)
                    Padding(
                      padding: EdgeInsets.only(bottom: message.text.trim().isEmpty ? 0 : 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ChatMediaView(parts: message.parts),
                      ),
                    ),
                  if (message.text.isNotEmpty)
                    SelectableText(
                      message.text,
                      style: const TextStyle(fontSize: 14.5, height: 1.35),
                    ),
                ],
              ),
            ),
            ),
            if (onMore != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onMore,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Edit · Copy · Delete',
                          style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.42)),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.more_horiz_rounded, size: 14, color: scheme.onSurface.withValues(alpha: 0.45)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final reasoning = message.reasoning;
    final text = message.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16, right: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const StudioMark(size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (reasoning.isNotEmpty && showThinking)
                  _ThinkingBlock(text: reasoning, streaming: message.streaming && text.isEmpty),
                if (message.tools.isNotEmpty || message.statusText != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _ToolTrace(tools: message.tools, status: message.statusText, onDecide: onDecide, onAlways: onAlways),
                  ),
                if (message.hasMedia)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: ChatMediaView(parts: message.parts),
                  ),
                if (text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: GlassSurface(
                      radius: 20,
                      blur: 16,
                      tint: 0.55,
                      padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
                      child: GenUiRichText(
                      data: text,
                      selectable: true,
                      streaming: message.streaming,
                      onPrompt: onPrompt,
                      styleSheet: MarkdownStyleSheet(
                        p: const TextStyle(fontSize: 14.5, height: 1.55),
                        h1: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                        h2: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        h3: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                        code: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                          backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
                        ),
                        codeblockDecoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        codeblockPadding: const EdgeInsets.all(10),
                        blockquoteDecoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(8),
                          border: Border(
                            left: BorderSide(color: scheme.primary.withValues(alpha: 0.5), width: 3),
                          ),
                        ),
                        a: TextStyle(color: scheme.primary),
                        horizontalRuleDecoration: BoxDecoration(color: scheme.outlineVariant),
                        listBullet: const TextStyle(fontSize: 14.5, height: 1.55),
                      ),
                    ),
                    ),
                  )
                else if (message.streaming && !suppressWait && (reasoning.isEmpty || !showThinking))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 1.8, color: scheme.primary),
                          ),
                          const SizedBox(width: 8),
                          Text('Thinking…', style: TextStyle(fontSize: 12.5, color: scheme.primary)),
                        ],
                      ),
                    ),
                  ),
                if (!message.streaming && text.isEmpty && message.tools.isEmpty && reasoning.isNotEmpty && showThinking)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'No answer text — the model spent the whole reply thinking.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
                          ),
                        ),
                        if (onRegenerate != null) ...[
                          const SizedBox(width: 6),
                          _ActionChip(icon: Icons.refresh_rounded, label: 'Regenerate', onTap: onRegenerate!),
                        ],
                      ],
                    ),
                  ),
                if (!message.streaming && text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        _ActionChip(
                          icon: Icons.copy_rounded,
                          label: 'Copy',
                          onTap: () => copyToClipboard(context, text),
                        ),
                        if (onRegenerate != null) ...[
                          const SizedBox(width: 6),
                          _ActionChip(icon: Icons.refresh_rounded, label: 'Regenerate', onTap: onRegenerate!),
                        ],
                        if (onMore != null) ...[
                          const SizedBox(width: 6),
                          Material(
                            color: scheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              onTap: onMore,
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: scheme.outlineVariant),
                                ),
                                child: Icon(Icons.more_horiz_rounded,
                                    size: 15, color: scheme.onSurface.withValues(alpha: 0.7)),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${text.length} chars · ~${(text.length / 4).ceil()} tokens'
                            '${message.tokS != null ? ' · ${message.tokS!.toStringAsFixed(1)} tok/s' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.45)),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ActionChip({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: scheme.onSurface.withValues(alpha: 0.7)),
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}


class _ToolTrace extends StatefulWidget {
  final List<Map<String, dynamic>> tools;
  final String? status;
  final Future<void> Function(Map<String, dynamic>, bool)? onDecide;
  final void Function(Map<String, dynamic>)? onAlways;
  const _ToolTrace({required this.tools, this.status, this.onDecide, this.onAlways});

  @override
  State<_ToolTrace> createState() => _ToolTraceState();
}

class _ToolTraceState extends State<_ToolTrace> {
  final Set<int> _open = {};

  static String _pretty(String raw) {
    final first = raw.split(',').first.trim();
    const map = {
      'web_search': 'Web search',
      'web_fetch': 'Web fetch',
      'python': 'Python',
      'code_execution': 'Code',
      'terminal': 'Terminal',
      'edit_file': 'Edit file',
      'view_image': 'View image',
      'generate_image': 'Image generation',
      'image_generation': 'Image generation',
      'edit_picture': 'Edit image',
      'generate_video': 'Video generation',
      'search_knowledge_base': 'Knowledge search',
      'search_conversation': 'Chat history search',
      'ask_user': 'Question for you',
      'update_todos': 'Task list',
      'deep_research': 'Deep research',
      'render_html': 'Canvas',
      'read_skill': 'Read skill',
      'create_skill': 'Create skill',
      'connect_app': 'Connect app',
    };
    if (map[first] != null) return map[first]!;
    final words = first.replaceAll('_', ' ');
    return words.isEmpty ? 'Tool' : words[0].toUpperCase() + words.substring(1);
  }

  static IconData _icon(String raw) {
    final n = raw.toLowerCase();
    if (n.contains('search') && n.contains('knowledge')) return Icons.menu_book_rounded;
    if (n.contains('web') || n.contains('search')) return Icons.public_rounded;
    if (n.contains('python') || n.contains('code') || n.contains('terminal')) return Icons.terminal_rounded;
    if (n.contains('edit') || n.contains('file')) return Icons.edit_document;
    if (n.contains('image') || n.contains('picture')) return Icons.image_outlined;
    if (n.contains('video')) return Icons.movie_creation_rounded;
    if (n.contains('todo') || n.contains('task')) return Icons.checklist_rounded;
    if (n.contains('ask_user') || n.contains('question')) return Icons.help_outline_rounded;
    if (n.contains('conversation')) return Icons.manage_search_rounded;
    if (n.contains('research')) return Icons.biotech_rounded;
    if (n.contains('skill')) return Icons.auto_awesome_outlined;
    return Icons.build_outlined;
  }

  String _argsPreview(Object? a) {
    var t = (a ?? '').toString().trim();
    if (t.startsWith('{')) {
      try {
        final j = jsonDecode(t);
        if (j is Map) {
          final q = j['query'] ?? j['code'] ?? j['url'] ?? j['command'] ?? j['prompt'] ?? j['path'];
          if (q != null) t = q.toString();
        }
      } catch (_) {}
    }
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final tools = widget.tools;
    final status = widget.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < tools.length; i++) ...[
          Builder(builder: (ctx) {
            final t = tools[i];
            final name = (t['name'] ?? 'tool').toString();
            final running = t['running'] == true;
            final awaiting = t['awaiting'] == true;
            final args = _argsPreview(t['args']);
            final result = (t['result'] ?? '').toString().trim();
            final open = _open.contains(i);
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: result.isEmpty ? null : () => setState(() => _open.contains(i) ? _open.remove(i) : _open.add(i)),
                child: GlassSurface(
                  radius: 16,
                  blur: 16,
                  tint: 0.42,
                  shadow: false,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(_icon(name), size: 15, color: scheme.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _pretty(name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface.withValues(alpha: 0.85)),
                            ),
                          ),
                          if (awaiting)
                            Icon(Icons.pan_tool_alt_rounded, size: 15, color: scheme.tertiary)
                          else if (running)
                            SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: scheme.primary))
                          else ...[
                            Icon(Icons.check_circle_rounded, size: 14, color: StudioColors.success),
                            if (result.isNotEmpty)
                              Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 16, color: scheme.onSurface.withValues(alpha: 0.5)),
                          ],
                        ],
                      ),
                      if (args.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2, left: 21),
                          child: Text(
                            args,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.6)),
                          ),
                        ),
                      if (awaiting)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, left: 21),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Needs your OK before it runs',
                                style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.65)),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  SizedBox(
                                    height: 30,
                                    child: OutlinedButton(
                                      onPressed: widget.onDecide == null ? null : () => widget.onDecide!(t, false),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 12),
                                        minimumSize: const Size(0, 30),
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                        foregroundColor: scheme.onSurface,
                                      ),
                                      child: const Text('Deny', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                    ),
                                  ),
                                  SizedBox(
                                    height: 30,
                                    child: OutlinedButton(
                                      onPressed: widget.onAlways == null || widget.onDecide == null ? null : () => widget.onAlways!(t),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 12),
                                        minimumSize: const Size(0, 30),
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                        foregroundColor: scheme.primary,
                                        side: BorderSide(color: scheme.primary.withValues(alpha: 0.5)),
                                      ),
                                      child: const Text('Always allow', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                    ),
                                  ),
                                  SizedBox(
                                    height: 30,
                                    child: FilledButton(
                                      onPressed: widget.onDecide == null ? null : () => widget.onDecide!(t, true),
                                      style: FilledButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 14),
                                        minimumSize: const Size(0, 30),
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      child: const Text('Allow', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      if (open && result.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6, left: 21),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 220),
                            child: SingleChildScrollView(
                              child: SelectableText(
                                result.length > 6000 ? '${result.substring(0, 6000)}…' : result,
                                style: TextStyle(fontSize: 11.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.75)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
        if (status != null && status.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.5, color: scheme.primary.withValues(alpha: 0.8))),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    status.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.6)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ThinkingBlock extends StatefulWidget {
  final String text;
  final bool streaming;
  const _ThinkingBlock({required this.text, this.streaming = false});

  @override
  State<_ThinkingBlock> createState() => _ThinkingBlockState();
}

class _ThinkingBlockState extends State<_ThinkingBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(Icons.chevron_right_rounded, size: 17, color: scheme.onSurface.withValues(alpha: 0.45)),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    widget.streaming ? 'Thinking…' : 'Thinking',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.55)),
                  ),
                  if (widget.streaming) ...[
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: scheme.primary.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_open)
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: scheme.onSurface.withValues(alpha: 0.035),
                borderRadius: BorderRadius.circular(10),
                border: Border(
                  left: BorderSide(color: scheme.primary.withValues(alpha: 0.35), width: 2),
                ),
              ),
              child: SelectableText(
                widget.text,
                style: TextStyle(fontSize: 12.5, height: 1.45, color: scheme.onSurface.withValues(alpha: 0.65)),
              ),
            ),
        ],
      ),
    );
  }
}

class _Composer extends StatefulWidget {
  final TextEditingController controller;
  final bool sending;
  final String? workingLabel;
  final FollowUpMode followUpMode;
  final VoidCallback onToggleFollowUp;
  final String? modelName;
  final bool modelReady;
  final VoidCallback onPickModel;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final List<PendingAttachment> pending;
  final bool picking;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemovePending;

  const _Composer({
    required this.controller,
    required this.sending,
    this.workingLabel,
    this.followUpMode = FollowUpMode.queue,
    required this.onToggleFollowUp,
    required this.modelName,
    required this.modelReady,
    required this.onPickModel,
    required this.onSend,
    required this.onStop,
    this.pending = const [],
    this.picking = false,
    required this.onAdd,
    required this.onRemovePending,
  });

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final _focusNode = FocusNode();
  bool _focused = false;
  bool _hasContent = false;

  bool _computeHasContent() =>
      widget.controller.text.trim().isNotEmpty || widget.pending.isNotEmpty;

  void _onControllerChanged() {
    if (!mounted) return;
    final now = _computeHasContent();
    if (now != _hasContent) setState(() => _hasContent = now);
  }

  @override
  void initState() {
    super.initState();
    _hasContent = _computeHasContent();
    widget.controller.addListener(_onControllerChanged);
    _focusNode.addListener(() {
      if (mounted && _focused != _focusNode.hasFocus) {
        setState(() => _focused = _focusNode.hasFocus);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    final now = _computeHasContent();
    if (now != _hasContent) _hasContent = now;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _focusNode.dispose();
    super.dispose();
  }

  /// While a reply is streaming the composer can hold a follow-up: this little
  /// button sends it according to the current Queue / Steer mode.
  Widget _followUpSendButton(double size) {
    final scheme = context.colors;
    final steer = widget.followUpMode == FollowUpMode.steer;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.14),
        shape: BoxShape.circle,
        border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: IconButton(
        onPressed: widget.onSend,
        tooltip: steer
            ? 'Steer: stop this reply and send this now'
            : 'Queue: send when this reply finishes',
        padding: EdgeInsets.zero,
        icon: Icon(
          steer ? Icons.bolt_rounded : Icons.low_priority_rounded,
          size: 20,
          color: scheme.primary,
        ),
      ),
    );
  }

  /// Queue / Steer toggle shown in the model row while (and before) a reply
  /// streams.
  Widget _followUpModePill(ColorScheme scheme) {
    final steer = widget.followUpMode == FollowUpMode.steer;
    return Tooltip(
      message: steer
          ? 'Steer: sending during a reply stops it and sends your message now'
          : 'Queue: messages typed during a reply wait and go out when it finishes',
      child: InkWell(
        onTap: widget.onToggleFollowUp,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: steer
                ? scheme.primary.withValues(alpha: 0.14)
                : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: steer ? scheme.primary.withValues(alpha: 0.4) : scheme.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                steer ? Icons.bolt_rounded : Icons.low_priority_rounded,
                size: 13,
                color: steer ? scheme.primary : scheme.onSurface.withValues(alpha: 0.6),
              ),
              const SizedBox(width: 4),
              Text(
                steer ? 'Steer' : 'Queue',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: steer ? scheme.primary : scheme.onSurface.withValues(alpha: 0.65),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    // Short viewports (landscape phones, and anywhere the keyboard is up) cannot
    // fit the stacked model chip row above the input, so collapse to one row.
    // Scaffold strips viewInsets from the body's MediaQuery, so read the
    // keyboard height straight from the view (physical px -> logical).
    final view = View.of(context);
    final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
    final compact = (MediaQuery.sizeOf(context).height - keyboard) < 400;
    final strip = widget.pending.isEmpty
        ? null
        : PendingAttachmentStrip(
            attachments: widget.pending,
            onRemove: widget.onRemovePending,
            enabled: !widget.sending,
          );
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: compact
          ? [?strip, _compactRow(context, scheme)]
          : [
              _modelRow(scheme),
              ?strip,
              const SizedBox(height: 2),
              _inputRow(context, scheme),
            ],
    );
    if (isGlassPlatform) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        child: GlassSurface(
          radius: 26,
          blur: 30,
          tint: 0.74,
          padding: EdgeInsets.fromLTRB(12, compact ? 4 : 7, 12, compact ? 4 : 7),
          child: SafeArea(top: false, child: column),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border(top: BorderSide(color: _focused ? scheme.primary : scheme.outlineVariant)),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        compact ? 4 : 8,
        12,
        (compact ? 4 : 8) + MediaQuery.of(context).viewPadding.bottom * 0.2,
      ),
      child: SafeArea(top: false, child: column),
    );
  }

  Widget _modelRow(ColorScheme scheme) {
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: widget.onPickModel,
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: widget.modelReady ? StudioColors.success : scheme.outline,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      widget.modelName ?? 'Select a model',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                  Icon(Icons.expand_more_rounded, size: 17, color: scheme.onSurface.withValues(alpha: 0.5)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        _followUpModePill(scheme),
      ],
    );
  }

  Widget _stopButton([double size = 40]) {
    final btn = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: StudioColors.danger.withValues(alpha: 0.12),
        shape: BoxShape.circle,
        border: Border.all(color: StudioColors.danger.withValues(alpha: 0.3)),
      ),
      child: IconButton(
        onPressed: widget.onStop,
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.stop_rounded, size: 20, color: StudioColors.danger),
      ),
    );
    final label = widget.workingLabel;
    if (label == null) return btn;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: StudioColors.danger.withValues(alpha: 0.85),
          ),
        ),
        const SizedBox(width: 8),
        btn,
      ],
    );
  }

  Widget _compactRow(BuildContext context, ColorScheme scheme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        IconButton(
          onPressed: widget.onPickModel,
          tooltip: widget.modelName ?? 'Select a model',
          visualDensity: VisualDensity.compact,
          icon: Icon(
            widget.modelReady ? Icons.smart_toy_rounded : Icons.smart_toy_outlined,
            size: 21,
            color: widget.modelReady ? scheme.primary : scheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
        _attachButton(scheme, 40),
        Expanded(child: _field(context, scheme)),
        const SizedBox(width: 6),
        if (widget.sending) ...[
          if (_hasContent) _followUpSendButton(36),
          if (_hasContent) const SizedBox(width: 4),
          _stopButton(),
        ] else
          _sendButton(40),
      ],
    );
  }

  Widget _attachButton(ColorScheme scheme, double size) {
    final busy = widget.picking;
    return SizedBox(
      width: size,
      height: size,
      child: IconButton(
        onPressed: widget.sending || busy ? null : widget.onAdd,
        tooltip: 'Attach photo, video, audio or file',
        padding: EdgeInsets.zero,
        icon: busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(Icons.attach_file_rounded, size: 22, color: scheme.onSurface.withValues(alpha: 0.62)),
      ),
    );
  }

  Widget _inputRow(BuildContext context, ColorScheme scheme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _attachButton(scheme, 42),
        const SizedBox(width: 2),
        Expanded(child: _field(context, scheme)),
        const SizedBox(width: 8),
        if (widget.sending) ...[
          if (_hasContent) _followUpSendButton(40),
          if (_hasContent) const SizedBox(width: 6),
          _stopButton(40),
        ] else
          _sendButton(44),
      ],
    );
  }

  Widget _field(BuildContext context, ColorScheme scheme) {
    return TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      minLines: 1,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(
        hintText: widget.sending
            ? (widget.followUpMode == FollowUpMode.steer
                ? 'Type to steer this reply…'
                : 'Type to queue a follow-up…')
            : 'Message the model…',
        filled: true,
        fillColor: isGlassPlatform
            ? Colors.white.withValues(alpha: context.isDark ? 0.07 : 0.32)
            : scheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: BorderSide(color: scheme.primary.withValues(alpha: 0.7), width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      ),
    );
  }

  Widget _sendButton(double size) {
    final scheme = context.colors;
    if (widget.sending) return _stopButton(size);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(scheme.primary, Colors.white, 0.22)!, scheme.primary],
        ),
        boxShadow: [
          BoxShadow(color: scheme.primary.withValues(alpha: 0.45), blurRadius: 14, offset: const Offset(0, 5)),
        ],
      ),
      child: FilledButton(
        onPressed: widget.onSend,
        style: FilledButton.styleFrom(
          padding: EdgeInsets.zero,
          backgroundColor: Colors.transparent,
          foregroundColor: scheme.onPrimary,
          shape: const CircleBorder(),
          minimumSize: Size(size, size),
          elevation: 0,
          shadowColor: Colors.transparent,
        ),
        child: Icon(Icons.arrow_upward_rounded, size: 20),
      ),
    );
  }
}

Future<void> copyToClipboard(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, 'Copied');
}
