import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/chat_options.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../core/system_prompt.dart';
import '../widgets/genui.dart';
import 'tools_page.dart';

/// Bottom sheet with the per-chat Unsloth Studio controls: thinking, built-in
/// tools, MCP connectors, knowledge-base grounding, deep research, tool
/// permissions, system prompt and sampling parameters.
Future<ChatOptions?> showChatToolsSheet(
  BuildContext context, {
  required ChatOptions initial,
  required StudioApi api,
}) {
  return showStudioSheet<ChatOptions>(
    context: context,
    isScrollControlled: true,
    scroll: true,
    builder: (ctx) => _ChatToolsSheet(initial: initial, api: api),
  );
}

class _ChatToolsSheet extends StatefulWidget {
  final ChatOptions initial;
  final StudioApi api;
  const _ChatToolsSheet({required this.initial, required this.api});

  @override
  State<_ChatToolsSheet> createState() => _ChatToolsSheetState();
}

class _ChatToolsSheetState extends State<_ChatToolsSheet> {
  late ChatOptions o;
  late final TextEditingController _system;
  late final TextEditingController _maxTokens;
  late final TextEditingController _seed;

  List<Map<String, dynamic>> _servers = [];
  List<Map<String, dynamic>> _kbs = [];
  Map<String, dynamic> _webSearch = {};
  bool _loading = true;
  String? _loadNote;

  @override
  void initState() {
    super.initState();
    o = widget.initial.copy();
    _system = TextEditingController(text: o.systemPrompt);
    _maxTokens = TextEditingController(text: o.maxTokens?.toString() ?? '');
    _seed = TextEditingController(text: o.seed?.toString() ?? '');
    _load();
  }

  @override
  void dispose() {
    _system.dispose();
    _maxTokens.dispose();
    _seed.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await Future.wait([
        widget.api.mcpServers().catchError((_) => <Map<String, dynamic>>[]),
        widget.api.knowledgeBases().catchError((_) => <Map<String, dynamic>>[]),
        widget.api.webSearchSettings().catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      setState(() {
        _servers = res[0] as List<Map<String, dynamic>>;
        _kbs = res[1] as List<Map<String, dynamic>>;
        _webSearch = res[2] as Map<String, dynamic>;
        // Keep ids valid if a server went away.
        final valid = _servers.map((s) => (s['id'] ?? '').toString()).toSet();
        o.mcpServerIds.removeWhere((id) => !valid.contains(id));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadNote = 'Could not load MCP / knowledge settings: $e';
      });
    }
  }

  void _reset() {
    final d = ChatOptions();
    setState(() {
      final keepServers = o.mcpServerIds;
      final keepKb = o.kbId;
      o = d;
      o.mcpServerIds.addAll(keepServers.where((id) =>
          _servers.any((s) => (s['id'] ?? '').toString() == id)));
      o.kbId = keepKb;
      _system.text = o.systemPrompt;
      _maxTokens.text = '';
      _seed.text = '';
    });
  }

  void _done() {
    o.systemPrompt = _system.text.trim();
    final mt = int.tryParse(_maxTokens.text.trim());
    o.maxTokens = (mt != null && mt > 0) ? mt : null;
    o.seed = int.tryParse(_seed.text.trim());
    Navigator.of(context).pop(o);
  }

  /// Opens the full MCP manager (add, test, refresh, enable, per-tool view)
  /// and reloads the server list when the user comes back.
  Future<void> _openMcpManager() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const McpServersPage()),
    );
    if (!mounted) return;
    setState(() => _loading = true);
    await _load();
  }

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(
          t.toUpperCase(),
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
            color: context.colors.onSurface.withValues(alpha: 0.55),
          ),
        ),
      );

  Widget _toolTile({
    required String label,
    required String subtitle,
    required IconData icon,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final scheme = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: value ? scheme.primary.withValues(alpha: 0.10) : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onChanged(!value),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: value ? scheme.primary.withValues(alpha: 0.45) : scheme.outlineVariant,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: value ? 0.18 : 0.09),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 17, color: scheme.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.3,
                          color: scheme.onSurface.withValues(alpha: 0.58),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: value,
                  onChanged: onChanged,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _slider({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    final scheme = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: scheme.primary,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _segmented<T>({
    required T groupValue,
    required List<(T, String)> items,
    required ValueChanged<T> onChanged,
  }) {
    return SegmentedButton<T>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        side: BorderSide(color: context.colors.outlineVariant),
      ),
      segments: [
        for (final it in items)
          ButtonSegment<T>(value: it.$1, label: Text(it.$2, maxLines: 1, overflow: TextOverflow.ellipsis)),
      ],
      selected: {groupValue},
      onSelectionChanged: (s) {
        if (s.isNotEmpty) onChanged(s.first);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final muted = TextStyle(fontSize: 12, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.58));
    final webAvailable = _webSearch['max_results'] != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Chat tools', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: scheme.onSurface)),
              ),
              TextButton(
                onPressed: _reset,
                child: const Text('Reset'),
              ),
            ],
          ),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary)),
                  const SizedBox(width: 8),
                  Text('Loading server tools…', style: muted),
                ],
              ),
            ),
          if (_loadNote != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_loadNote!, style: TextStyle(fontSize: 12, color: StudioColors.warning)),
            ),

          _title('Thinking'),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Let the model think first', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: scheme.onSurface)),
                    ),
                    Switch(
                      value: o.thinking,
                      onChanged: (v) => setState(() => o.thinking = v),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ],
                ),
                if (o.thinking) ...[
                  const SizedBox(height: 4),
                  _segmented<String>(
                    groupValue: o.reasoningEffort,
                    items: const [('low', 'Low'), ('medium', 'Medium'), ('high', 'High')],
                    onChanged: (v) => setState(() => o.reasoningEffort = v),
                  ),
                ],
              ],
            ),
          ),

          _title('Tools'),
          _toolTile(
            label: 'Web search',
            subtitle: webAvailable
                ? 'Search the web (up to ${_webSearch['max_results']} results per query) and read pages.'
                : 'Search the web and read pages.',
            icon: Icons.travel_explore_rounded,
            value: o.tools.contains('web_search'),
            onChanged: (v) => setState(() => v ? o.tools.add('web_search') : o.tools.remove('web_search')),
          ),
          _toolTile(
            label: 'Code execution',
            subtitle: 'Python sandbox, terminal, file edit and image viewing.',
            icon: Icons.terminal_rounded,
            value: o.tools.contains('code_execution'),
            onChanged: (v) => setState(() => v ? o.tools.add('code_execution') : o.tools.remove('code_execution')),
          ),
          _toolTile(
            label: 'Image generation',
            subtitle: 'Let the model draw and edit images in the chat (needs a connected image model).',
            icon: Icons.image_rounded,
            value: o.tools.contains('image_generation'),
            onChanged: (v) => setState(() => v ? o.tools.add('image_generation') : o.tools.remove('image_generation')),
          ),
          _toolTile(
            label: 'Video generation',
            subtitle: 'Let the model make short videos in the chat (needs a connected video model).',
            icon: Icons.movie_creation_rounded,
            value: o.tools.contains('video_generation'),
            onChanged: (v) => setState(() => v ? o.tools.add('video_generation') : o.tools.remove('video_generation')),
          ),
          _toolTile(
            label: 'Ask me questions',
            subtitle: 'Let the model pause and offer a few choices when a decision is yours.',
            icon: Icons.help_rounded,
            value: o.tools.contains('ask_user'),
            onChanged: (v) => setState(() => v ? o.tools.add('ask_user') : o.tools.remove('ask_user')),
          ),
          _toolTile(
            label: 'Task list',
            subtitle: 'The model keeps a to-do list while it works through a multi-step job.',
            icon: Icons.checklist_rounded,
            value: o.tools.contains('task_list'),
            onChanged: (v) => setState(() => v ? o.tools.add('task_list') : o.tools.remove('task_list')),
          ),
          _toolTile(
            label: 'Chat history search',
            subtitle: 'Let the model search earlier in this chat once it grows long.',
            icon: Icons.manage_search_rounded,
            value: o.tools.contains('chat_history'),
            onChanged: (v) => setState(() => v ? o.tools.add('chat_history') : o.tools.remove('chat_history')),
          ),
          _toolTile(
            label: 'Studio skills',
            subtitle: 'Let the model read your enabled Studio skills when a task matches one.',
            icon: Icons.auto_awesome_rounded,
            value: o.tools.contains('skills'),
            onChanged: (v) => setState(() => v ? o.tools.add('skills') : o.tools.remove('skills')),
          ),
          _toolTile(
            label: 'Deep research',
            subtitle: 'Plan, search and cite across multiple steps.',
            icon: Icons.biotech_rounded,
            value: o.deepResearch,
            onChanged: (v) => setState(() => o.deepResearch = v),
          ),

          _title('Knowledge'),
          _toolTile(
            label: 'Search a knowledge base',
            subtitle: 'Ground replies in your RAG knowledge bases.',
            icon: Icons.menu_book_rounded,
            value: o.searchKnowledge,
            onChanged: (v) => setState(() => o.searchKnowledge = v),
          ),
          if (o.searchKnowledge) ...[
            const SizedBox(height: 2),
            if (_kbs.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('No knowledge bases yet — create one in the Knowledge tab.', style: muted),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('All knowledge bases'),
                    selected: o.kbId == null || o.kbId!.isEmpty,
                    onSelected: (_) => setState(() => o.kbId = null),
                  ),
                  for (final kb in _kbs)
                    ChoiceChip(
                      label: Text((kb['name'] ?? kb['id'] ?? 'KB').toString(), overflow: TextOverflow.ellipsis),
                      selected: o.kbId == (kb['id'] ?? '').toString(),
                      onSelected: (_) => setState(() => o.kbId = (kb['id'] ?? '').toString()),
                    ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _slider(
                label: 'Top-k chunks',
                valueText: o.ragTopK.round().toString(),
                value: o.ragTopK.toDouble(),
                min: 1,
                max: 12,
                divisions: 11,
                onChanged: (v) => setState(() => o.ragTopK = v.round()),
              ),
            ),
          ],

          _title('MCP connectors'),
          _toolTile(
            label: 'Use MCP servers',
            subtitle: 'Let the model call tools from your connected MCP servers.',
            icon: Icons.hub_rounded,
            value: o.mcpEnabled,
            onChanged: (v) => setState(() {
              o.mcpEnabled = v;
              // Turning it on with nothing picked means every enabled server;
              // pre-tick them so the selection is visible and editable.
              if (v && o.mcpServerIds.isEmpty) {
                o.mcpServerIds.addAll(_servers
                    .map((s) => (s['id'] ?? '').toString())
                    .where((id) => id.isNotEmpty));
              }
            }),
          ),
          if (o.mcpEnabled) ...[
            if (_servers.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('No MCP servers saved on this Studio server yet.', style: muted),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in _servers)
                      FilterChip(
                        avatar: (s['probe_error'] ?? '').toString().isNotEmpty
                            ? Icon(Icons.error_outline_rounded, size: 15, color: StudioColors.warning)
                            : null,
                        label: Text(
                          '${(s['display_name'] ?? s['name'] ?? s['id'] ?? 'Server').toString()}'
                          '${s['is_enabled'] == false ? ' (off)' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected: o.mcpServerIds.contains((s['id'] ?? '').toString()),
                        onSelected: (v) {
                          final id = (s['id'] ?? '').toString();
                          setState(() => v ? o.mcpServerIds.add(id) : o.mcpServerIds.remove(id));
                        },
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 6),
              child: Text(
                o.mcpServerIds.isEmpty
                    ? 'Every enabled MCP server on this Studio host will be used.'
                    : '${o.mcpServerIds.length} server${o.mcpServerIds.length == 1 ? '' : 's'} picked — untick one to drop it.',
                style: muted,
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openMcpManager,
                    icon: const Icon(Icons.hub_outlined, size: 17),
                    label: const Text('Manage MCP servers'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                  ),
                ),
              ],
            ),
          ),

          _title('Tool permissions'),
          _segmented<String>(
            groupValue: o.permissionMode,
            items: const [('auto', 'Auto'), ('ask', 'Ask each'), ('off', 'No ask')],
            onChanged: (v) => setState(() => o.permissionMode = v),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              o.permissionMode == 'auto'
                  ? 'Auto — high-risk tool calls wait for your Allow/Deny; the rest run immediately.'
                  : o.permissionMode == 'ask'
                      ? 'Ask each — every tool call waits for Allow/Deny in the chat.'
                      : 'No ask — tools run without confirmation.',
              style: TextStyle(fontSize: 11.5, height: 1.35, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55)),
            ),
          ),
          Consumer<AppState>(
            builder: (ctx, app, _) {
              final allowed = app.autoAllowTools.toList()..sort();
              if (allowed.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _title('Always allowed'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final n in allowed)
                        InputChip(
                          label: Text(n, style: const TextStyle(fontSize: 12)),
                          onDeleted: () => app.disallowTool(n),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'These tools skip Allow/Deny in every chat. Tap × to make one ask again.',
                      style: TextStyle(fontSize: 11.5, height: 1.35, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55)),
                    ),
                  ),
                ],
              );
            },
          ),

          _title('System prompt'),
          TextField(
            controller: _system,
            minLines: 2,
            maxLines: 5,
            style: const TextStyle(fontSize: 13.5, height: 1.4),
            decoration: InputDecoration(
              hintText: 'Empty uses the built-in prompt',
              helperText: 'Sent with every reply. GenUI card instructions are added automatically if missing.',
              helperMaxLines: 2,
            ),
          ),

          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ActionChip(
                avatar: Icon(Icons.auto_awesome_rounded, size: 14, color: scheme.primary),
                label: const Text('Add GenUI cards', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  if (_system.text.contains('tagged genui')) return;
                  final base = _system.text.trim();
                  _system.text = (base.isEmpty ? '' : '$base\n\n') + genUiSystemPrompt;
                  _system.selection = TextSelection.collapsed(offset: _system.text.length);
                  setState(() {});
                },
              ),
              ActionChip(
                avatar: Icon(Icons.cleaning_services_rounded, size: 14, color: scheme.onSurface.withValues(alpha: 0.6)),
                label: const Text('Reset to default', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _system.text = defaultSystemPrompt;
                  _system.selection = TextSelection.collapsed(offset: _system.text.length);
                }),
              ),
            ],
          ),

          _title('Sampling'),
          _slider(
            label: 'Temperature',
            valueText: o.temperature.toStringAsFixed(2),
            value: o.temperature,
            min: 0,
            max: 2,
            divisions: 40,
            onChanged: (v) => setState(() => o.temperature = v),
          ),
          _slider(
            label: 'Top-p',
            valueText: o.topP.toStringAsFixed(2),
            value: o.topP,
            min: 0.05,
            max: 1,
            divisions: 38,
            onChanged: (v) => setState(() => o.topP = v),
          ),
          _slider(
            label: 'Top-k',
            valueText: o.topK.round().toString(),
            value: o.topK,
            min: 0,
            max: 200,
            divisions: 40,
            onChanged: (v) => setState(() => o.topK = v.roundToDouble()),
          ),
          _slider(
            label: 'Min-p',
            valueText: o.minP.toStringAsFixed(2),
            value: o.minP,
            min: 0,
            max: 0.5,
            divisions: 50,
            onChanged: (v) => setState(() => o.minP = v),
          ),
          _slider(
            label: 'Repetition penalty',
            valueText: o.repetitionPenalty.toStringAsFixed(2),
            value: o.repetitionPenalty,
            min: 0.8,
            max: 2,
            divisions: 60,
            onChanged: (v) => setState(() => o.repetitionPenalty = v),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _maxTokens,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 13.5),
                  decoration: const InputDecoration(labelText: 'Max tokens', hintText: 'auto'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _seed,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 13.5),
                  decoration: const InputDecoration(labelText: 'Seed', hintText: 'random'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _done,
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Apply to this chat'),
            ),
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}
