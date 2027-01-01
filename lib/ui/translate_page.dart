import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../services/create_prompt_store.dart';
import 'create_actions.dart';
import 'create_prompt_sheets.dart';

/// Translate tab: streaming chat-based text translation.
class TranslatePage extends StatefulWidget {
  const TranslatePage({super.key});

  @override
  State<TranslatePage> createState() => _TranslatePageState();
}

class _TranslatePageState extends State<TranslatePage> with AutomaticKeepAliveClientMixin {
  static const _languages = [
    'Auto detect',
    'English',
    'Spanish',
    'French',
    'German',
    'Italian',
    'Portuguese',
    'Russian',
    'Chinese',
    'Japanese',
    'Korean',
    'Arabic',
    'Hindi',
  ];

  final _input = TextEditingController();
  List<ModelInfo> _models = [];
  ModelInfo? _selected;
  bool _loading = false;
  String _source = 'Auto detect';
  String _target = 'Spanish';
  String _out = '';
  bool _streaming = false;
  bool _stopRequested = false;
  String? _error;
  final List<Map<String, String>> _history = [];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    CreateActions.instance.promptFill.addListener(_onPromptFill);
    super.initState();
    _loadModels();
  }

  @override
  void dispose() {
    CreateActions.instance.promptFill.removeListener(_onPromptFill);
    _input.dispose();
    super.dispose();
  }

  Future<void> _loadModels() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() => _loading = true);
    try {
      final ms = await api.models();
      final usable = ms.where((m) => !m.isEmbedding).toList();
      if (!mounted) return;
      setState(() {
        _models = usable;
        _selected = usable.where((m) => m.loaded).firstOrNull ?? usable.firstOrNull;
      });
    } catch (_) {
      // Keep the current list; translation can still be attempted.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickModel() async {
    final picked = await showStudioSheet<ModelInfo>(
      context: context,
      scroll: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Choose a model', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            if (_models.isEmpty)
              const Text('No models reported by the server.')
            else
              for (final m in _models)
                ListTile(
                  title: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(m.id, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: StatusPill(
                    label: m.loaded ? 'Loaded' : 'Not loaded',
                    color: m.loaded ? StudioColors.success : StudioColors.warning,
                  ),
                  onTap: () => Navigator.of(ctx).pop(m),
                ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _selected = picked);
  }

  Future<void> _translate() async {
    final api = context.read<AppState>().api;
    if (api == null || _streaming) return;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    unawaited(CreatePromptStore().recordPrompt('translate', text));
    setState(() {
      _streaming = true;
      _stopRequested = false;
      _error = null;
      _out = '';
    });
    final systemPrompt = _source == 'Auto detect'
        ? 'You are a precise translator. Translate the user text into $_target. Reply with ONLY the translation — no notes, no quotes, no extra formatting.'
        : 'You are a precise translator. Translate the user text from $_source into $_target. Reply with ONLY the translation — no notes, no quotes, no extra formatting.';
    try {
      final stream = api.chatStream(
        messages: [
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': text},
        ],
        model: _selected?.id ?? 'default',
      );
      await for (final ev in stream) {
        if (_stopRequested) break;
        if (!mounted) break;
        if (ev.key == 'text') {
          setState(() => _out += ev.value);
        }
      }
      if (mounted && _out.isNotEmpty) {
        setState(() {
          _history.insert(0, {'src': _source, 'tgt': _target, 'input': text, 'output': _out});
          if (_history.length > 10) _history.removeLast();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is StudioApiException ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => _streaming = false);
    }
  }

  void _swapLanguages() {
    setState(() {
      if (_source == 'Auto detect') {
        _source = _target;
        _target = 'English';
      } else {
        final tmp = _source;
        _source = _target;
        _target = tmp;
      }
    });
  }

  void _onPromptFill() {
    final h = CreateActions.instance.promptFill.value;
    if (h == null || h.kind != 'translate' || !mounted) return;
    setState(() {
      _input.text = h.text;
      _input.selection = TextSelection.collapsed(offset: h.text.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = context.watch<AppState>();
    if (app.api == null) {
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: const [
          EmptyState(
            icon: Icons.translate_rounded,
            title: 'No server connected',
            message: 'Connect to a server first.',
          ),
        ],
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (_selected == null && !_loading) ...[
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('No local model is loaded', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  'Translation may still work — the server can auto-load a model.',
                  style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.6)),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  icon: const Icon(Icons.model_training_rounded),
                  label: const Text('Pick a model'),
                  onPressed: _pickModel,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_selected != null) ...[
          Row(
            children: [
              StatusPill(
                label: _selected!.loaded ? 'Loaded' : 'Not loaded',
                color: _selected!.loaded ? StudioColors.success : StudioColors.warning,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _selected!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(onPressed: _pickModel, child: const Text('Change')),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _source,
                decoration: const InputDecoration(labelText: 'From', border: OutlineInputBorder()),
                items: [
                  for (final l in _languages)
                    DropdownMenuItem(value: l, child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _source = v ?? _source),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: IconButton(
                icon: const Icon(Icons.swap_horiz_rounded),
                tooltip: 'Swap languages',
                onPressed: _swapLanguages,
              ),
            ),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _target,
                decoration: const InputDecoration(labelText: 'To', border: OutlineInputBorder()),
                items: [
                  for (final l in _languages)
                    DropdownMenuItem(value: l, child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _target = v ?? _target),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final pair in [
                ('EN', 'ES', 'English', 'Spanish'),
                ('EN', 'JA', 'English', 'Japanese'),
                ('EN', 'FR', 'English', 'French'),
                ('EN', 'DE', 'English', 'German'),
                ('ES', 'EN', 'Spanish', 'English'),
              ])
                ActionChip(
                  label: Text('${pair.$1} → ${pair.$2}', style: const TextStyle(fontSize: 11.5)),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: () => setState(() {
                    _source = pair.$3;
                    _target = pair.$4;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 10),
        TextField(
          controller: _input,
          minLines: 4,
          maxLines: 10,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Enter text to translate…',
            border: const OutlineInputBorder(),
            suffixIcon: _input.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear_rounded),
                    tooltip: 'Clear',
                    onPressed: () => setState(() => _input.clear()),
                  ),
          ),
        ),
          PromptAssistStrip(
            controller: _input,
            kind: 'translate',
            onChanged: () => setState(() {}),
          ),
        const SizedBox(height: 14),
        if (_streaming)
          FilledButton.icon(
            icon: const Icon(Icons.stop_rounded),
            label: const Text('Stop'),
            onPressed: () => setState(() => _stopRequested = true),
          )
        else
          FilledButton.icon(
            icon: const Icon(Icons.translate_rounded),
            label: const Text('Translate'),
            onPressed: _input.text.trim().isEmpty ? null : _translate,
          ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          ErrorBox(_error!, onRetry: _translate),
        ],
        if (_out.isNotEmpty) ...[
          const SizedBox(height: 14),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(_out, style: const TextStyle(fontSize: 15, height: 1.55)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _out));
                        toast(context, 'Copied');
                      },
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_out.length} chars',
                      style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                    ),
                    const Spacer(),
                    TextButton(onPressed: _streaming ? null : _translate, child: const Text('Translate again')),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_history.isNotEmpty) ...[
          const SectionHeader('History'),
          for (final h in _history)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: StudioCard(
                onTap: () => setState(() {
                  _input.text = h['input'] ?? '';
                  _out = h['output'] ?? '';
                  if ((h['src'] ?? '').isNotEmpty) _source = h['src']!;
                  if ((h['tgt'] ?? '').isNotEmpty) _target = h['tgt']!;
                }),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusPill(label: h['tgt'] ?? '', color: StudioColors.info),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            h['input'] ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.65)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      h['output'] ?? '',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, height: 1.45),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
