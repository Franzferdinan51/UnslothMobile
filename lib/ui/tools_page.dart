import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Extra Prompts / Skills / MCP calls, built on [StudioApi]'s public verbs.
extension ToolsApi on StudioApi {
  /// GET /api/prompts/lists -> {lists: [...]}
  Future<List<Map<String, dynamic>>> fetchPromptLists() async {
    final j = await get('/api/prompts/lists');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['lists'] is List) {
      for (final e in j['lists'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// GET /api/prompts/entries -> {entries: [...]}
  Future<List<Map<String, dynamic>>> fetchPromptEntries() async {
    final j = await get('/api/prompts/entries');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['entries'] is List) {
      for (final e in j['entries'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// PUT /api/prompts/entries/{entry_id}
  Future<void> putPromptEntry(Map<String, dynamic> entry) async {
    final id = (entry['id'] ?? '').toString();
    await put('/api/prompts/entries/${Uri.encodeComponent(id)}', entry);
  }

  /// DELETE /api/prompts/entries/{entry_id}
  Future<void> deletePromptEntry(String id) async {
    await delete('/api/prompts/entries/${Uri.encodeComponent(id)}');
  }

  /// PUT /api/prompts/lists/{list_id}
  Future<void> putPromptList(Map<String, dynamic> list) async {
    final id = (list['id'] ?? '').toString();
    await put('/api/prompts/lists/${Uri.encodeComponent(id)}', list);
  }

  /// DELETE /api/prompts/lists/{list_id}
  Future<void> deletePromptList(String id) async {
    await delete('/api/prompts/lists/${Uri.encodeComponent(id)}');
  }

  /// GET /api/skills -> bare JSON array of skill records.
  Future<List<Map<String, dynamic>>> fetchSkills() async {
    final j = await get('/api/skills');
    final out = <Map<String, dynamic>>[];
    if (j is List) {
      for (final e in j) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// PUT /api/skills/{name}/enabled with body {enabled}.
  Future<void> setSkillEnabled(String name, bool enabled) async {
    await put('/api/skills/${Uri.encodeComponent(name)}/enabled', {'enabled': enabled});
  }

  /// GET /api/mcp/servers/ -> bare JSON array of server records.
  Future<List<Map<String, dynamic>>> fetchMcpServers() async {
    final j = await get('/api/mcp/servers/');
    final out = <Map<String, dynamic>>[];
    if (j is List) {
      for (final e in j) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// GET /api/mcp/servers/{server_id}/tools -> bare JSON array.
  /// Throws StudioApiException(409) when tools have not been refreshed yet.
  Future<List<Map<String, dynamic>>> fetchMcpTools(String serverId) async {
    final j = await get('/api/mcp/servers/$serverId/tools');
    final out = <Map<String, dynamic>>[];
    if (j is List) {
      for (final e in j) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// POST /api/mcp/servers/{server_id}/refresh -> probe result.
  Future<Map<String, dynamic>> refreshMcpServer(String serverId) async {
    final j = await post('/api/mcp/servers/$serverId/refresh', const <String, dynamic>{});
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// POST /api/mcp/servers/test with body {url, server_id?} -> probe result.
  Future<Map<String, dynamic>> testMcpServer(String url, {String? serverId}) async {
    final body = <String, dynamic>{'url': url};
    if (serverId != null && serverId.isNotEmpty) body['server_id'] = serverId;
    final j = await post('/api/mcp/servers/test', body);
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// POST /api/mcp/servers/ -> created server record.
  Future<Map<String, dynamic>> createMcpServer({
    required String displayName,
    required String url,
    Map<String, String>? headers,
    bool isEnabled = true,
    bool useOauth = false,
  }) async {
    final body = <String, dynamic>{
      'display_name': displayName,
      'url': url,
      'is_enabled': isEnabled,
      'use_oauth': useOauth,
    };
    if (headers != null && headers.isNotEmpty) body['headers'] = headers;
    final j = await post('/api/mcp/servers/', body);
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// PUT /api/mcp/servers/{server_id} with body {is_enabled: enabled}.
  Future<Map<String, dynamic>> setMcpServerEnabled(String serverId, bool enabled) async {
    final j = await put('/api/mcp/servers/${Uri.encodeComponent(serverId)}', {'is_enabled': enabled});
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }
}

String _str(Map<String, dynamic> m, String key) => (m[key] ?? '').toString();

num? _num(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}

bool _bool(Map<String, dynamic> m, String key) => m[key] == true;

String _shortText(String text, int maxChars) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.length <= maxChars) return flat;
  return '${flat.substring(0, maxChars - 1)}…';
}

// ---------------------------------------------------------------------------
// Prompts
// ---------------------------------------------------------------------------

class PromptsPage extends StatefulWidget {
  const PromptsPage({super.key});

  @override
  State<PromptsPage> createState() => _PromptsPageState();
}

class _PromptsPageState extends State<PromptsPage> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _lists = [];
  List<Map<String, dynamic>> _entries = [];
  bool _loading = true;
  String? _error;
  final _searchController = TextEditingController();
  String _query = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final api = context.read<AppState>().api;
    if (api == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Not connected';
      });
      return;
    }
    try {
      final results = await Future.wait([api.fetchPromptLists(), api.fetchPromptEntries()]);
      if (!mounted) return;
      setState(() {
        _lists = results[0];
        _entries = results[1];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  bool _entryMatches(Map<String, dynamic> e) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return _str(e, 'name').toLowerCase().contains(q) || _str(e, 'text').toLowerCase().contains(q);
  }

  void _openEntry(Map<String, dynamic> e) {
    showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _str(e, 'name').isEmpty ? 'Untitled prompt' : _str(e, 'name'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            if (_str(e, 'kind').isNotEmpty) KVRow('Kind', _str(e, 'kind')),
            if (_str(e, 'itemId').isNotEmpty) KVRow('Item ID', _str(e, 'itemId')),
            const SizedBox(height: 10),
            const Text('Prompt', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(_str(e, 'text'), style: const TextStyle(fontSize: 13, height: 1.45)),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      _openEntryForm(e);
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _deleteEntry(e),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete'),
                    style: OutlinedButton.styleFrom(foregroundColor: StudioColors.danger),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _openEntryForm([Map<String, dynamic>? entry]) {
    showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _PromptEntryForm(
        initial: entry,
        onChanged: (message) async {
          if (!mounted) return;
          toast(context, message);
          await _refresh();
        },
      ),
    );
  }

  Future<void> _deleteEntry(Map<String, dynamic> e) async {
    Navigator.of(context).pop();
    final id = _str(e, 'id');
    if (id.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete prompt?'),
        content: Text('“${_str(e, 'name').isEmpty ? 'Untitled prompt' : _str(e, 'name')}” will be removed from the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().api!.deletePromptEntry(id);
      if (!mounted) return;
      toast(context, 'Deleted prompt');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Delete failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Prompts'),
        actions: [
          IconButton(
            tooltip: 'New prompt',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _openEntryForm(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'Search prompts…',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
                isDense: true,
              ),
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _refresh));
    }
    if (_lists.isEmpty && _entries.isEmpty) {
      return EmptyState(
        icon: Icons.format_list_bulleted_rounded,
        title: 'No prompts yet',
        message: 'Saved prompt lists and entries will show up here.',
        action: FilledButton(onPressed: _refresh, child: const Text('Refresh')),
      );
    }
    final byId = {for (final e in _entries) _str(e, 'id'): e};
    final inLists = <String>{};
    for (final l in _lists) {
      final items = l['items'];
      if (items is List) inLists.addAll(items.map((e) => e.toString()));
    }
    final unlisted = _entries.where((e) => !inLists.contains(_str(e, 'id'))).toList();

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (_lists.isNotEmpty) ...[
            SectionHeader('Lists', trailing: '${_lists.length}'),
            const SizedBox(height: 8),
            for (final l in _lists) _PromptListTile(list: l, byId: byId, matches: _entryMatches, onEntry: _openEntry, query: _query),
          ],
          if (unlisted.isNotEmpty) ...[
            const SizedBox(height: 14),
            SectionHeader('Unlisted entries', trailing: '${unlisted.length}'),
            const SizedBox(height: 8),
            for (final e in unlisted.where(_entryMatches)) _PromptEntryRow(entry: e, onTap: () => _openEntry(e)),
          ],
          if (_query.isNotEmpty && _lists.every((l) {
            final items = l['items'];
            if (items is! List) return true;
            return items.every((id) => byId[id.toString()] == null || !_entryMatches(byId[id.toString()]!));
          }) && unlisted.where(_entryMatches).isEmpty)
            EmptyState(
              icon: Icons.search_off_rounded,
              title: 'No matches',
              message: 'No prompt entries match “$_query”.',
            ),
        ],
      ),
    );
  }
}

class _PromptListTile extends StatelessWidget {
  final Map<String, dynamic> list;
  final Map<String, Map<String, dynamic>> byId;
  final bool Function(Map<String, dynamic>) matches;
  final void Function(Map<String, dynamic>) onEntry;
  final String query;

  const _PromptListTile({required this.list, required this.byId, required this.matches, required this.onEntry, required this.query});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final rawItems = list['items'];
    final ids = rawItems is List ? rawItems.map((e) => e.toString()).toList() : <String>[];
    final resolved = ids.map((id) => byId[id]).whereType<Map<String, dynamic>>().toList();
    final shown = resolved.where(matches).toList();
    if (query.trim().isNotEmpty && shown.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: StudioCard(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          title: Text(
            _str(list, 'name').isEmpty ? 'Unnamed list' : _str(list, 'name'),
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            '${shown.length} of ${resolved.length} entries',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
          ),
          children: [
            for (final e in shown) _PromptEntryRow(entry: e, onTap: () => onEntry(e)),
          ],
        ),
      ),
    );
  }
}

class _PromptEntryRow extends StatelessWidget {
  final Map<String, dynamic> entry;
  final VoidCallback onTap;

  const _PromptEntryRow({required this.entry, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final kind = _str(entry, 'kind');
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.description_outlined, size: 18, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _str(entry, 'name').isEmpty ? 'Untitled' : _str(entry, 'name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _shortText(_str(entry, 'text'), 120),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
            if (kind.isNotEmpty) ...[
              const SizedBox(width: 8),
              StatusPill(label: kind, color: StudioColors.info),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Skills
// ---------------------------------------------------------------------------

class SkillsPage extends StatefulWidget {
  const SkillsPage({super.key});

  @override
  State<SkillsPage> createState() => _SkillsPageState();
}

class _SkillsPageState extends State<SkillsPage> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _skills = [];
  bool _loading = true;
  String? _error;
  final _searchController = TextEditingController();
  String _query = '';
  final Set<String> _busy = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final api = context.read<AppState>().api;
    if (api == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Not connected';
      });
      return;
    }
    try {
      final list = await api.fetchSkills();
      if (!mounted) return;
      setState(() {
        _skills = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  Future<void> _toggleEnabled(Map<String, dynamic> skill, bool target) async {
    final name = _str(skill, 'name');
    if (!target) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Disable this skill?'),
          content: Text('$name will be disabled on the server.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Disable')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy.add(name));
    try {
      await context.read<AppState>().api!.setSkillEnabled(name, target);
      if (!mounted) return;
      toast(context, target ? 'Enabled $name' : 'Disabled $name');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Failed to update $name: $e');
    } finally {
      if (mounted) setState(() => _busy.remove(name));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Skills')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'Search skills…',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
                isDense: true,
              ),
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _refresh));
    }
    if (_skills.isEmpty) {
      return EmptyState(
        icon: Icons.extension_outlined,
        title: 'No skills installed',
        message: 'Skills installed on the server will show up here.',
        action: FilledButton(onPressed: _refresh, child: const Text('Refresh')),
      );
    }
    final q = _query.trim().toLowerCase();
    final shown = q.isEmpty
        ? _skills
        : _skills.where((s) {
            return _str(s, 'name').toLowerCase().contains(q) ||
                _str(s, 'description').toLowerCase().contains(q) ||
                _str(s, 'source').toLowerCase().contains(q);
          }).toList();
    if (shown.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: 'No matches',
        message: 'No skills match “$_query”.',
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          SectionHeader('Skills', trailing: '${shown.length}'),
          const SizedBox(height: 8),
          for (final s in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SkillCard(skill: s, busy: _busy.contains(_str(s, 'name')), onToggle: (v) => _toggleEnabled(s, v)),
            ),
        ],
      ),
    );
  }
}

class _SkillCard extends StatelessWidget {
  final Map<String, dynamic> skill;
  final bool busy;
  final ValueChanged<bool> onToggle;

  const _SkillCard({required this.skill, required this.busy, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(skill, 'name');
    final description = _str(skill, 'description');
    final enabled = _bool(skill, 'enabled');
    return StudioCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name.isEmpty ? 'Unnamed skill' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (_str(skill, 'source').isNotEmpty) ...[
                      const SizedBox(width: 6),
                      StatusPill(label: _str(skill, 'source'), color: StudioColors.info),
                    ],
                    if (_bool(skill, 'shadowed')) ...[
                      const SizedBox(width: 6),
                      const StatusPill(label: 'Shadowed', color: StudioColors.warning),
                    ],
                    if (!_bool(skill, 'valid')) ...[
                      const SizedBox(width: 6),
                      const StatusPill(label: 'Invalid', color: StudioColors.danger),
                    ],
                  ],
                ),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    _shortText(description, 200),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.65)),
                  ),
                ],
                if (_str(skill, 'error').isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    _str(skill, 'error'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: StudioColors.danger),
                  ),
                ],
              ],
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.all(10),
              child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else
            Switch(value: enabled, onChanged: onToggle),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// MCP servers
// ---------------------------------------------------------------------------

class McpServersPage extends StatefulWidget {
  const McpServersPage({super.key});

  @override
  State<McpServersPage> createState() => _McpServersPageState();
}

class _McpServersPageState extends State<McpServersPage> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _servers = [];
  bool _loading = true;
  String? _error;
  final Set<String> _expanded = {};
  final Map<String, List<Map<String, dynamic>>> _toolsById = {};
  final Set<String> _loadingTools = {};
  final Map<String, String> _testResultById = {};
  final Set<String> _testing = {};
  final Set<String> _toggling = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final api = context.read<AppState>().api;
    if (api == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Not connected';
      });
      return;
    }
    try {
      final list = await api.fetchMcpServers();
      if (!mounted) return;
      setState(() {
        _servers = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  Future<void> _toggleExpand(Map<String, dynamic> server) async {
    final id = _str(server, 'id');
    if (_expanded.contains(id)) {
      setState(() => _expanded.remove(id));
      return;
    }
    setState(() => _expanded.add(id));
    if (_toolsById.containsKey(id)) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() => _loadingTools.add(id));
    try {
      List<Map<String, dynamic>> tools;
      try {
        tools = await api.fetchMcpTools(id);
      } on StudioApiException catch (e) {
        if (e.status != 409) rethrow;
        // Tools not cached yet: refresh, then read them again.
        await api.refreshMcpServer(id);
        tools = await api.fetchMcpTools(id);
      }
      if (!mounted) return;
      setState(() => _toolsById[id] = tools);
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Failed to load tools: $e');
      setState(() => _expanded.remove(id));
    } finally {
      if (mounted) setState(() => _loadingTools.remove(id));
    }
  }

  Future<void> _testServer(Map<String, dynamic> server) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    final id = _str(server, 'id');
    final url = _str(server, 'url');
    if (url.isEmpty) return;
    setState(() => _testing.add(id));
    try {
      final result = await api.testMcpServer(url, serverId: id);
      if (!mounted) return;
      final ok = _bool(result, 'ok');
      final count = _num(result, 'tool_count');
      final message = ok
          ? 'OK · ${count ?? 0} tools'
          : (_str(result, 'error').isNotEmpty ? _str(result, 'error') : _str(result, 'reason').isNotEmpty ? _str(result, 'reason') : 'Test failed');
      setState(() => _testResultById[id] = message);
      toast(context, message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _testResultById[id] = e is StudioApiException ? e.message : 'Test failed: $e');
    } finally {
      if (mounted) setState(() => _testing.remove(id));
    }
  }

  Future<void> _toggleServer(Map<String, dynamic> server, bool enabled) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    final id = _str(server, 'id');
    if (id.isEmpty || _toggling.contains(id)) return;
    final before = _bool(server, 'is_enabled');
    setState(() {
      _toggling.add(id);
      server['is_enabled'] = enabled;
    });
    try {
      final updated = await api.setMcpServerEnabled(id, enabled);
      if (!mounted) return;
      setState(() {
        for (final e in updated.entries) {
          server[e.key] = e.value;
        }
        server['is_enabled'] = updated['is_enabled'] is bool ? updated['is_enabled'] as bool : enabled;
        _toggling.remove(id);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        server['is_enabled'] = before;
        _toggling.remove(id);
      });
      toast(context, e is StudioApiException ? e.message : 'Could not update server: $e');
    }
  }

  Future<void> _openAddServer() async {
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _AddMcpServerSheet(
        onCreated: (name) async {
          if (!mounted) return;
          toast(context, 'Added ${name.isEmpty ? 'server' : name}');
          await _refresh();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('MCP Servers'),
        actions: [
          IconButton(
            tooltip: 'Add server',
            icon: const Icon(Icons.add_rounded),
            onPressed: _openAddServer,
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _refresh));
    }
    if (_servers.isEmpty) {
      return EmptyState(
        icon: Icons.dns_outlined,
        title: 'No MCP servers',
        message: 'Add a remote MCP server, or one configured on the Studio server will show up here.',
        action: FilledButton.icon(
          onPressed: _openAddServer,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Add server'),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          SectionHeader('Servers', trailing: '${_servers.length}'),
          const SizedBox(height: 8),
          for (final s in _servers)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _McpServerCard(
                server: s,
                expanded: _expanded.contains(_str(s, 'id')),
                tools: _toolsById[_str(s, 'id')],
                loadingTools: _loadingTools.contains(_str(s, 'id')),
                testResult: _testResultById[_str(s, 'id')],
                testing: _testing.contains(_str(s, 'id')),
                busy: _toggling.contains(_str(s, 'id')),
                onEnabledChanged: (v) => _toggleServer(s, v),
                onToggleExpand: () => _toggleExpand(s),
                onTest: () => _testServer(s),
              ),
            ),
        ],
      ),
    );
  }
}

class _McpServerCard extends StatelessWidget {
  final Map<String, dynamic> server;
  final bool expanded;
  final List<Map<String, dynamic>>? tools;
  final bool loadingTools;
  final String? testResult;
  final bool testing;
  final bool busy;
  final ValueChanged<bool> onEnabledChanged;
  final VoidCallback onToggleExpand;
  final VoidCallback onTest;

  const _McpServerCard({
    required this.server,
    required this.expanded,
    required this.tools,
    required this.loadingTools,
    required this.testResult,
    required this.testing,
    required this.busy,
    required this.onEnabledChanged,
    required this.onToggleExpand,
    required this.onTest,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(server, 'display_name');
    final url = _str(server, 'url');
    final program = _str(server, 'program');
    final transport = program.isNotEmpty ? 'stdio' : (url.isNotEmpty ? 'HTTP' : '—');
    return StudioCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onToggleExpand,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                name.isEmpty ? 'Unnamed server' : name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                            StatusPill(
                              label: _bool(server, 'is_enabled') ? 'Enabled' : 'Disabled',
                              color: _bool(server, 'is_enabled') ? StudioColors.success : StudioColors.warning,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [transport, if (program.isNotEmpty) program, if (url.isNotEmpty) url].join('  ·  '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.55)),
                        ),
                      ],
                    ),
                  ),
                  if (busy)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(0, 4, 8, 0),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else
                    Switch(
                      value: _bool(server, 'is_enabled'),
                      onChanged: (v) => onEnabledChanged(v),
                    ),
                  Icon(
                    expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('Tools', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 8),
                      if (tools != null) StatusPill(label: '${tools!.length}', color: StudioColors.info),
                      const Spacer(),
                      if (url.isNotEmpty)
                        TextButton.icon(
                          onPressed: testing ? null : onTest,
                          icon: testing
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.bug_report_outlined, size: 16),
                          label: const Text('Test'),
                        ),
                    ],
                  ),
                  if (loadingTools)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (tools == null)
                    Text(
                      'Tools not loaded yet.',
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.6)),
                    )
                  else if (tools!.isEmpty)
                    Text(
                      'No tools reported by this server.',
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.6)),
                    )
                  else
                    for (final t in tools!) _McpToolRow(tool: t),
                  if (testResult != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Test: $testResult',
                      style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.7)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _McpToolRow extends StatelessWidget {
  final Map<String, dynamic> tool;

  const _McpToolRow({required this.tool});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(tool, 'name');
    final title = _str(tool, 'title');
    final description = _str(tool, 'description');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.build_outlined, size: 16, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isNotEmpty ? title : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                if (name.isNotEmpty && title.isNotEmpty)
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.45)),
                  ),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    _shortText(description, 160),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.6)),
                  ),
                ],
              ],
            ),
          ),
          if (_bool(tool, 'readOnly')) ...[
            const SizedBox(width: 6),
            const StatusPill(label: 'Read-only', color: StudioColors.success),
          ],
          if (_bool(tool, 'destructive')) ...[
            const SizedBox(width: 6),
            const StatusPill(label: 'Destructive', color: StudioColors.danger),
          ],
        ],
      ),
    );
  }
}

class _PromptEntryForm extends StatefulWidget {
  final Map<String, dynamic>? initial;
  final Future<void> Function(String message) onChanged;

  const _PromptEntryForm({this.initial, required this.onChanged});

  @override
  State<_PromptEntryForm> createState() => _PromptEntryFormState();
}

class _PromptEntryFormState extends State<_PromptEntryForm> {
  static const _kinds = <String>['image', 'video', 'audio', 'music'];

  late final TextEditingController _name;
  late final TextEditingController _text;
  late final TextEditingController _itemId;
  String? _kind;
  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final e = widget.initial ?? const <String, dynamic>{};
    _name = TextEditingController(text: _str(e, 'name'));
    _text = TextEditingController(text: _str(e, 'text'));
    _itemId = TextEditingController(text: _str(e, 'itemId'));
    final k = _str(e, 'kind');
    _kind = _kinds.contains(k) ? k : null;
  }

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    _itemId.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    final text = _text.text.trim();
    if (name.isEmpty || text.isEmpty) {
      setState(() => _error = 'Name and prompt text are required.');
      return;
    }
    final api = context.read<AppState>().api;
    if (api == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final initial = widget.initial;
    final id = initial != null && _str(initial, 'id').isNotEmpty
        ? _str(initial, 'id')
        : 'p${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final created = initial != null && _num(initial, 'createdAt') != null ? _num(initial, 'createdAt')!.toInt() : now;
    final entry = <String, dynamic>{
      'id': id,
      'name': name,
      'text': _text.text,
      'createdAt': created,
      'updatedAt': now,
    };
    if (_kind != null) entry['kind'] = _kind;
    final itemId = _itemId.text.trim();
    if (itemId.isNotEmpty) entry['itemId'] = itemId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.putPromptEntry(entry);
      if (!mounted) return;
      final cb = widget.onChanged;
      Navigator.of(context).pop();
      cb(_isEdit ? 'Saved prompt' : 'Created prompt');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is StudioApiException ? e.message : 'Save failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final options = <String?>[null, ..._kinds];
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_isEdit ? 'Edit prompt' : 'New prompt', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            autofocus: !_isEdit,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _text,
            maxLines: 6,
            minLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Prompt', alignLabelWithHint: true),
          ),
          const SizedBox(height: 12),
          Text('Kind', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.6))),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final k in options)
                ChoiceChip(
                  label: Text(k ?? 'None'),
                  selected: _kind == k,
                  onSelected: _busy ? null : (_) => setState(() => _kind = k),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _itemId,
            decoration: const InputDecoration(labelText: 'Item ID (optional)', hintText: 'Library item this prompt belongs to'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(fontSize: 12.5, color: StudioColors.danger)),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _save,
              child: _busy
                  ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_isEdit ? 'Save changes' : 'Create prompt'),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddMcpServerSheet extends StatefulWidget {
  final Future<void> Function(String name) onCreated;

  const _AddMcpServerSheet({required this.onCreated});

  @override
  State<_AddMcpServerSheet> createState() => _AddMcpServerSheetState();
}

class _AddMcpServerSheetState extends State<_AddMcpServerSheet> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _headers = TextEditingController();
  bool _useOauth = false;
  bool _busy = false;
  bool _testing = false;
  String? _error;
  String? _testResult;
  bool _testOk = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _headers.dispose();
    super.dispose();
  }

  Map<String, String> _parseHeaders(String raw) {
    final out = <String, String>{};
    for (final line in raw.split('\n')) {
      final i = line.indexOf(':');
      if (i <= 0) continue;
      final k = line.substring(0, i).trim();
      final v = line.substring(i + 1).trim();
      if (k.isNotEmpty) out[k] = v;
    }
    return out;
  }

  Future<void> _test() async {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _error = 'Server URL is required.');
      return;
    }
    if (_testing || _busy) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() {
      _testing = true;
      _testResult = null;
      _error = null;
    });
    try {
      final result = await api.testMcpServer(url);
      if (!mounted) return;
      final ok = _bool(result, 'ok');
      final count = _num(result, 'tool_count');
      final msg = ok
          ? 'Connection OK · ${count ?? 0} tools'
          : (_str(result, 'error').isNotEmpty
              ? _str(result, 'error')
              : _str(result, 'reason').isNotEmpty
                  ? _str(result, 'reason')
                  : 'Connection test failed');
      setState(() {
        _testOk = ok;
        _testResult = msg;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testResult = e is StudioApiException ? e.message : 'Connection test failed: $e';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    if (_busy || _testing) return;
    final name = _name.text.trim();
    final url = _url.text.trim();
    if (name.isEmpty || url.isEmpty) {
      setState(() => _error = 'Name and URL are required.');
      return;
    }
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.createMcpServer(
        displayName: name,
        url: url,
        headers: _parseHeaders(_headers.text),
        useOauth: _useOauth,
      );
      if (!mounted) return;
      final cb = widget.onCreated;
      Navigator.of(context).pop();
      cb(name);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is StudioApiException ? e.message : 'Add failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Add MCP server', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Point Studio at a remote MCP endpoint.', style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.6))),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Display name'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Server URL', hintText: 'https://example.com/mcp'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _headers,
            maxLines: 3,
            minLines: 2,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Headers (optional)', hintText: 'Authorization: Bearer …', alignLabelWithHint: true),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _useOauth,
            onChanged: _busy ? null : (v) => setState(() => _useOauth = v),
            title: const Text('Use OAuth sign-in', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: Text('Sign in from the server after adding it.', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55))),
          ),
          if (_testResult != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(_testOk ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded, size: 16, color: _testOk ? StudioColors.success : StudioColors.danger),
                const SizedBox(width: 6),
                Expanded(child: Text(_testResult!, style: TextStyle(fontSize: 12.5, color: _testOk ? StudioColors.success : StudioColors.danger))),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontSize: 12.5, color: StudioColors.danger)),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: (_testing || _busy) ? null : _test,
                  icon: _testing ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.wifi_tethering_rounded, size: 18),
                  label: Text(_testing ? 'Testing…' : 'Test connection'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: (_busy || _testing) ? null : _save,
                  child: _busy
                      ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Add server'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
