import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/model_picker.dart';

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
  ModelInfo? _active;
  /// Set when the chat targets a model served by an external provider
  /// (OpenRouter, OpenAI, a Custom / LM Studio endpoint…). Such models are
  /// never loaded on this host — Studio forwards the request to the provider.
  ExternalModel? _external;
  bool _loading = true;
  bool _sending = false;
  bool _stopRequested = false;
  String? _error;

  // Generation settings
  double _temperature = 0.6;
  double _topP = 0.95;
  int? _maxTokens;
  String _systemPrompt = '';
  bool _thinking = true;

  bool get _hasModel => _external != null || _active != null;
  String get _modelLabel => _external?.shortName ?? _active?.shortName ?? '';
  String get _threadModelId => _external?.threadModelId ?? _active?.id ?? '';

  @override
  void initState() {
    super.initState();
    _thread = widget.thread;
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    if (api == null) {
      setState(() {
        _loading = false;
        _error = 'Not connected';
      });
      return;
    }
    try {
      final models = await api.models();
      var providers = <StudioProvider>[];
      try {
        providers = await api.providers();
      } catch (_) {}
      final msgs = _thread == null ? <ChatMessage>[] : await api.messages(_thread!.id);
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
        _error = e.toString();
      });
    }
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
    // Keep the thread's model in sync so it reopens on the same model in Studio too.
    final t = _thread;
    if (t != null) {
      try {
        await context.read<AppState>().api?.updateThreadModel(t.id, c.id);
      } catch (_) {}
    }
  }

  Future<void> _openParams() async {
    final result = await showStudioSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final scheme = ctx.colors;
          Widget slider(String label, double value, double min, double max, ValueChanged<double> onChanged) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      Text(value.toStringAsFixed(2),
                          style: TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.6))),
                    ],
                  ),
                  Slider(
                    value: value.clamp(min, max),
                    min: min,
                    max: max,
                    divisions: ((max - min) * 20).round(),
                    onChanged: (v) {
                      onChanged(v);
                      setSheet(() {});
                    },
                  ),
                ],
              ),
            );
          }

          return Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Generation settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  slider('Temperature', _temperature, 0, 2, (v) => _temperature = v),
                  slider('Top-p', _topP, 0, 1, (v) => _topP = v),
                  const SizedBox(height: 8),
                  TextField(
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Max tokens (blank = until end)'),
                    onChanged: (v) => _maxTokens = int.tryParse(v.trim()),
                    controller: TextEditingController(text: _maxTokens?.toString() ?? ''),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: TextEditingController(text: _systemPrompt),
                    minLines: 2,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'System prompt',
                      hintText: 'You are a helpful assistant…',
                    ),
                    onChanged: (v) => _systemPrompt = v,
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _thinking,
                    onChanged: (v) {
                      _thinking = v;
                      setSheet(() {});
                    },
                    title: const Text('Show model thinking', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    subtitle: const Text('Display the reasoning stream when the model provides one',
                        style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    result;
    if (mounted) setState(() {});
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    if (!_hasModel) {
      toast(context, 'Pick a model first — tap the model chip');
      await _pickModel();
      return;
    }
    final api = context.read<AppState>().api!;
    setState(() {
      _sending = true;
      _stopRequested = false;
      _error = null;
      _messages.add(ChatMessage(id: 'u${_id()}', role: 'user', parts: [ChatPart('text', text)]));
      _messages.add(ChatMessage(id: 'a${_id()}', role: 'assistant', parts: [], streaming: true));
    });
    _input.clear();
    _jumpToBottom();

    await _runCompletion(api, _messages.last);
  }

  /// Re-run the last assistant turn (drops the previous answer first).
  Future<void> _regenerate() async {
    if (_sending || !_hasModel) return;
    if (_messages.length < 2 || _messages.last.role != 'assistant') return;
    final api = context.read<AppState>().api!;
    setState(() {
      _messages.removeLast();
      _sending = true;
      _stopRequested = false;
      _error = null;
      _messages.add(ChatMessage(id: 'a${_id()}', role: 'assistant', parts: [], streaming: true));
    });
    _jumpToBottom();
    await _runCompletion(api, _messages.last);
  }

  /// Streams a reply for [assistant] from everything already in [_messages].
  Future<void> _runCompletion(StudioApi api, ChatMessage assistant) async {
    final idx = _messages.indexOf(assistant);
    final history = _messages.sublist(0, idx < 0 ? _messages.length - 1 : idx);
    final payload = <Map<String, String>>[];
    for (final m in history) {
      final body = m.text.trim();
      if (body.isEmpty) continue;
      payload.add({'role': m.role, 'content': body});
    }
    try {
      final stream = api.chatStream(
        messages: payload,
        model: _active?.id ?? _external?.model ?? 'default',
        external: _external,
        temperature: _temperature,
        topP: _topP,
        maxTokens: _maxTokens,
        systemPrompt: _systemPrompt,
        thinking: _thinking,
      );
      await for (final ev in stream) {
        if (_stopRequested) break;
        if (ev.key == 'reasoning') {
          final i = assistant.parts.indexWhere((p) => p.type == 'reasoning');
          if (i == -1) {
            assistant.parts.add(ChatPart('reasoning', ev.value));
          } else {
            assistant.parts[i].text += ev.value;
          }
        } else if (ev.key == 'text') {
          final i = assistant.parts.indexWhere((p) => p.type == 'text');
          if (i == -1) {
            assistant.parts.add(ChatPart('text', ev.value));
          } else {
            assistant.parts[i].text += ev.value;
          }
        }
        if (mounted) setState(() {});
        _jumpToBottom();
      }
      assistant.streaming = false;
      if (assistant.parts.isEmpty) {
        assistant.parts.add(ChatPart('text', _stopRequested ? '(stopped)' : '(empty response)'));
      }
      await _persist(api);
    } catch (e) {
      assistant.streaming = false;
      if (assistant.parts.isEmpty) _messages.remove(assistant);
      if (mounted) {
        setState(() {
          _error = e is StudioApiException ? e.message : e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _jumpToBottom();
      }
    }
  }

  Future<void> _persist(StudioApi api) async {
    try {
      var t = _thread;
      if (t == null) {
        final first = _messages.firstWhere((m) => m.isUser, orElse: () => _messages.first);
        var title = first.text.replaceAll('\n', ' ').trim();
        if (title.length > 46) title = '${title.substring(0, 44)}…';
        if (title.isEmpty) title = 'New Chat';
        t = ChatThread(
          id: '__LOCALID_${_id(8)}',
          title: title,
          modelId: _threadModelId,
          createdAt: DateTime.now().millisecondsSinceEpoch,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
        await api.saveThread(t);
        _thread = t;
      }
      await api.syncMessages(t.id, _messages);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) toast(context, 'Chat saved locally only: $e');
    }
  }

  void _stop() {
    setState(() => _stopRequested = true);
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
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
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
            onPressed: _openParams,
            icon: const Icon(Icons.tune_rounded),
            tooltip: 'Generation settings',
          ),
        ],
      ),
      body: Column(
        children: [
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
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                        itemCount: _messages.length,
                        itemBuilder: (ctx, i) => _MessageBubble(
                          message: _messages[i],
                          showThinking: _thinking,
                          onRegenerate: (!_sending && i == _messages.length - 1 && !_messages[i].isUser)
                              ? _regenerate
                              : null,
                        ),
                      ),
          ),
          _Composer(
            controller: _input,
            sending: _sending,
            modelName: _hasModel ? _modelLabel : null,
            modelReady: _hasModel,
            onPickModel: _pickModel,
            onSend: _send,
            onStop: _stop,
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
      children: [
        Center(child: StudioMark(size: 54)),
        const SizedBox(height: 18),
        Text(
          providerName != null ? 'Ask a provider model' : 'Ask a local model',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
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
        const SizedBox(height: 22),
        _SuggestionCard(
          onPick: onSuggestion,
          models: const [
            'Summarise this document in five bullet points',
            'Write a Python script that renames files by date',
            'Explain how LoRA fine-tuning works, simply',
          ],
        ),
        const SizedBox(height: 14),
        Center(
          child: OutlinedButton.icon(
            onPressed: onPick,
            icon: const Icon(Icons.memory_rounded, size: 18),
            label: Text(modelName ?? 'Choose a model'),
          ),
        ),
      ],
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  final List<String> models;
  final ValueChanged<String>? onPick;
  const _SuggestionCard({required this.models, this.onPick});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return StudioCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        children: [
          for (final s in models)
            InkWell(
              onTap: () => onPick?.call(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.lightbulb_outline_rounded, size: 16, color: scheme.onSurface.withValues(alpha: 0.4)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(s, style: TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.8))),
                    ),
                  ],
                ),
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
  final VoidCallback? onRegenerate;
  const _MessageBubble({required this.message, this.showThinking = true, this.onRegenerate});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final isUser = message.isUser;

    if (isUser) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12, left: 40),
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: context.isDark ? 0.22 : 0.14),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(4),
              ),
            ),
            child: SelectableText(
              message.text,
              style: const TextStyle(fontSize: 14.5, height: 1.4),
            ),
          ),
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
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.auto_awesome_rounded, size: 15, color: scheme.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (reasoning.isNotEmpty && showThinking)
                  _ThinkingBlock(text: reasoning, streaming: message.streaming && text.isEmpty),
                if (text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: MarkdownBody(
                      data: text,
                      selectable: true,
                      styleSheet: MarkdownStyleSheet(
                        p: const TextStyle(fontSize: 14.5, height: 1.5),
                        code: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                          backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
                        ),
                        codeblockDecoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        blockquoteDecoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        h1: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                        h2: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        h3: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                        listBullet: const TextStyle(fontSize: 14.5, height: 1.5),
                      ),
                    ),
                  )
                else if (message.streaming)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary),
                        ),
                        const SizedBox(width: 8),
                        Text('Thinking…', style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.55))),
                      ],
                    ),
                  ),
                if (!message.streaming && text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: const Size(0, 28),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => copyToClipboard(context, text),
                          icon: const Icon(Icons.copy_rounded, size: 13),
                          label: const Text('Copy', style: TextStyle(fontSize: 11.5)),
                        ),
                        if (onRegenerate != null)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: const Size(0, 28),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: onRegenerate,
                            icon: const Icon(Icons.refresh_rounded, size: 14),
                            label: const Text('Regenerate', style: TextStyle(fontSize: 11.5)),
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.psychology_alt_outlined, size: 15, color: scheme.onSurface.withValues(alpha: 0.5)),
                  const SizedBox(width: 6),
                  Text(
                    widget.streaming ? 'Thinking…' : 'Thinking',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.55)),
                  ),
                  Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      size: 17, color: scheme.onSurface.withValues(alpha: 0.45)),
                ],
              ),
            ),
          ),
          if (_open)
            Container(
              margin: const EdgeInsets.only(top: 2),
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

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final bool sending;
  final String? modelName;
  final bool modelReady;
  final VoidCallback onPickModel;
  final VoidCallback onSend;
  final VoidCallback onStop;

  const _Composer({
    required this.controller,
    required this.sending,
    required this.modelName,
    required this.modelReady,
    required this.onPickModel,
    required this.onSend,
    required this.onStop,
  });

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
    return Container(
      decoration: BoxDecoration(
        color: context.isDark ? const Color(0xFF1C1C1C) : const Color(0xFFFEFEFD),
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        compact ? 4 : 8,
        12,
        (compact ? 4 : 8) + MediaQuery.of(context).viewPadding.bottom * 0.2,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: compact
              ? [_compactRow(context, scheme)]
              : [
                  _modelRow(scheme),
                  const SizedBox(height: 2),
                  _inputRow(context, scheme),
                ],
        ),
      ),
    );
  }

  Widget _modelRow(ColorScheme scheme) {
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: onPickModel,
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
                      color: modelReady ? StudioColors.success : scheme.outline,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      modelName ?? 'Select a model',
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
        if (sending)
          TextButton.icon(
            onPressed: onStop,
            icon: const Icon(Icons.stop_circle_outlined, size: 17, color: StudioColors.danger),
            label: const Text('Stop', style: TextStyle(color: StudioColors.danger, fontSize: 12.5)),
          ),
      ],
    );
  }

  Widget _compactRow(BuildContext context, ColorScheme scheme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        IconButton(
          onPressed: onPickModel,
          tooltip: modelName ?? 'Select a model',
          visualDensity: VisualDensity.compact,
          icon: Icon(
            modelReady ? Icons.smart_toy_rounded : Icons.smart_toy_outlined,
            size: 21,
            color: modelReady ? scheme.primary : scheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
        Expanded(child: _field(context, scheme)),
        const SizedBox(width: 6),
        if (sending)
          SizedBox(
            width: 40,
            height: 40,
            child: IconButton(
              onPressed: onStop,
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.stop_circle_outlined, size: 24, color: StudioColors.danger),
            ),
          )
        else
          _sendButton(40),
      ],
    );
  }

  Widget _inputRow(BuildContext context, ColorScheme scheme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: _field(context, scheme)),
        const SizedBox(width: 8),
        _sendButton(44),
      ],
    );
  }

  Widget _field(BuildContext context, ColorScheme scheme) {
    return TextField(
      controller: controller,
      minLines: 1,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(
        hintText: 'Message the model…',
        filled: true,
        fillColor: context.isDark ? const Color(0xFF262626) : const Color(0xFFF3F3F1),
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
    return SizedBox(
      width: size,
      height: size,
      child: FilledButton(
        onPressed: sending ? null : onSend,
        style: FilledButton.styleFrom(
          padding: EdgeInsets.zero,
          shape: const CircleBorder(),
          minimumSize: Size(size, size),
        ),
        child: Icon(sending ? Icons.hourglass_top_rounded : Icons.arrow_upward_rounded, size: 20),
      ),
    );
  }
}

Future<void> copyToClipboard(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, 'Copied');
}
