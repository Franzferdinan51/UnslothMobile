import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Extra Characters calls, built on [StudioApi]'s public verbs.
extension CharactersApi on StudioApi {
  /// GET /api/characters/personas -> {personas: [...]}
  Future<List<Map<String, dynamic>>> fetchPersonas() async {
    final j = await get('/api/characters/personas');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['personas'] is List) {
      for (final e in j['personas'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// GET /api/characters -> {characters: [...]}
  Future<List<Map<String, dynamic>>> fetchCharacters() async {
    final j = await get('/api/characters');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['characters'] is List) {
      for (final e in j['characters'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// DELETE /api/characters/personas/{persona_id}
  Future<void> deletePersona(String id) async {
    await delete('/api/characters/personas/$id');
  }

  /// DELETE /api/characters/{character_id}
  Future<void> deleteCharacter(String id) async {
    await delete('/api/characters/$id');
  }

  /// POST /api/characters/{character_id}/duplicate
  Future<void> duplicateCharacter(String id) async {
    await post('/api/characters/$id/duplicate', const <String, dynamic>{});
  }

  /// GET /api/characters/assistant-templates -> {templates: [...]}
  Future<List<Map<String, dynamic>>> fetchCharacterTemplates() async {
    final j = await get('/api/characters/assistant-templates');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['templates'] is List) {
      for (final e in j['templates'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// POST /api/characters/assistant-templates/{template_id}
  Future<Map<String, dynamic>> createCharacterFromTemplate(String templateId) async {
    final j = await post('/api/characters/assistant-templates/${Uri.encodeComponent(templateId)}', const <String, dynamic>{});
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// POST /api/characters
  Future<Map<String, dynamic>> createCharacter({
    required String name,
    String? description,
    String? personality,
    String? scenario,
    String? firstMes,
    String? systemPrompt,
  }) async {
    final body = <String, dynamic>{'name': name.trim()};
    if (description != null && description.trim().isNotEmpty) body['description'] = description.trim();
    if (personality != null && personality.trim().isNotEmpty) body['personality'] = personality.trim();
    if (scenario != null && scenario.trim().isNotEmpty) body['scenario'] = scenario.trim();
    if (firstMes != null && firstMes.trim().isNotEmpty) body['firstMes'] = firstMes.trim();
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) body['systemPrompt'] = systemPrompt.trim();
    final j = await post('/api/characters', body);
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

DateTime? _msDate(Map<String, dynamic> m, String key) {
  final v = _num(m, key);
  if (v == null || v == 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(v.toInt());
}

String _dateText(Map<String, dynamic> m, String key) {
  final d = _msDate(m, key);
  if (d == null) return '—';
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _shortText(String text, int maxChars) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.length <= maxChars) return flat;
  return '${flat.substring(0, maxChars - 1)}…';
}

class CharactersPage extends StatefulWidget {
  const CharactersPage({super.key});

  @override
  State<CharactersPage> createState() => _CharactersPageState();
}

class _CharactersPageState extends State<CharactersPage> with AutomaticKeepAliveClientMixin {
  int _tab = 0; // 0 = Personas, 1 = Characters
  List<Map<String, dynamic>> _personas = [];
  List<Map<String, dynamic>> _characters = [];
  bool _loading = true;
  String? _error;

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
      final results = await Future.wait([api.fetchPersonas(), api.fetchCharacters()]);
      if (!mounted) return;
      setState(() {
        _personas = results[0];
        _characters = results[1];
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

  Future<void> _deletePersona(Map<String, dynamic> p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete persona?'),
        content: Text('${_str(p, 'name')} will be removed. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().api!.deletePersona(_str(p, 'id'));
      if (!mounted) return;
      Navigator.of(context).pop();
      toast(context, 'Deleted ${_str(p, 'name')}');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Delete failed: $e');
    }
  }

  Future<void> _deleteCharacter(Map<String, dynamic> c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete character?'),
        content: Text('${_str(c, 'name')} will be removed. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().api!.deleteCharacter(_str(c, 'id'));
      if (!mounted) return;
      Navigator.of(context).pop();
      toast(context, 'Deleted ${_str(c, 'name')}');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Delete failed: $e');
    }
  }

  Future<void> _duplicateCharacter(Map<String, dynamic> c) async {
    try {
      await context.read<AppState>().api!.duplicateCharacter(_str(c, 'id'));
      if (!mounted) return;
      Navigator.of(context).pop();
      toast(context, 'Duplicated ${_str(c, 'name')}');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Duplicate failed: $e');
    }
  }

  bool _creating = false;

  Future<void> _openTemplates() async {
    final api = context.read<AppState>().api;
    if (api == null || _creating) return;
    List<Map<String, dynamic>> templates;
    try {
      templates = await api.fetchCharacterTemplates();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Could not load templates: $e');
      return;
    }
    if (!mounted) return;
    if (templates.isEmpty) {
      toast(context, 'No templates on the server');
      return;
    }
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('New from template', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'Pick a starting point — you can edit it after.',
              style: TextStyle(fontSize: 12.5, color: sheet.colors.onSurface.withValues(alpha: 0.6)),
            ),
            const SizedBox(height: 12),
            for (final t in templates)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: StudioCard(
                  padding: EdgeInsets.zero,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _createFromTemplate(t),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_str(t, 'emoji').isEmpty ? '✨' : _str(t, 'emoji'), style: const TextStyle(fontSize: 22)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _str(t, 'name').isEmpty ? _str(t, 'id') : _str(t, 'name'),
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                ),
                                if (_str(t, 'category').isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    _str(t, 'category'),
                                    style: TextStyle(fontSize: 11.5, color: sheet.colors.onSurface.withValues(alpha: 0.55)),
                                  ),
                                ],
                                if (_str(t, 'summary').isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    _str(t, 'summary'),
                                    style: TextStyle(fontSize: 12.5, height: 1.35, color: sheet.colors.onSurface.withValues(alpha: 0.75)),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(Icons.add_circle_outline_rounded, size: 20, color: sheet.colors.primary),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _createFromTemplate(Map<String, dynamic> t) async {
    if (_creating) return;
    final api = context.read<AppState>().api;
    final id = _str(t, 'id');
    if (api == null || id.isEmpty) return;
    Navigator.of(context).pop();
    setState(() => _creating = true);
    try {
      await api.createCharacterFromTemplate(id);
      if (!mounted) return;
      final name = _str(t, 'name');
      toast(context, 'Created ${name.isEmpty ? 'character' : name}');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Create failed: $e');
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _openNewCharacter() async {
    if (_creating) return;
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _NewCharacterSheet(onCreated: _afterCreate),
    );
  }

  Future<void> _afterCreate(String name) async {
    if (!mounted) return;
    toast(context, 'Created $name');
    await _refresh();
  }

  void _openPersona(Map<String, dynamic> p) {
    showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _PersonaSheet(persona: p, onDelete: () => _deletePersona(p)),
    );
  }

  void _openCharacter(Map<String, dynamic> c) {
    showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _CharacterSheet(
        character: c,
        onDelete: () => _deleteCharacter(c),
        onDuplicate: () => _duplicateCharacter(c),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Characters')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Personas'), icon: Icon(Icons.person_outline_rounded, size: 16)),
                      ButtonSegment(value: 1, label: Text('Characters'), icon: Icon(Icons.people_outline_rounded, size: 16)),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (v) => setState(() => _tab = v.first),
                  ),
                ),
              ],
            ),
          ),
          if (_tab == 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _creating ? null : _openNewCharacter,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New character'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _creating ? null : _openTemplates,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Text('From template'),
                    ),
                  ),
                ],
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
    if (_tab == 0) {
      if (_personas.isEmpty) {
        return EmptyState(
          icon: Icons.person_outline_rounded,
          title: 'No personas yet',
          message: 'Personas you create on the server will show up here.',
          action: FilledButton(onPressed: _refresh, child: const Text('Refresh')),
        );
      }
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            SectionHeader('Personas', trailing: '${_personas.length}'),
            for (final p in _personas)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PersonaCard(persona: p, onTap: () => _openPersona(p)),
              ),
          ],
        ),
      );
    }
    if (_characters.isEmpty) {
      return EmptyState(
        icon: Icons.people_outline_rounded,
        title: 'No characters yet',
        message: 'Pick a template or create one from scratch.',
        action: FilledButton.icon(
          onPressed: _openTemplates,
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          label: const Text('From template'),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          SectionHeader('Characters', trailing: '${_characters.length}'),
          for (final c in _characters)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CharacterCard(character: c, onTap: () => _openCharacter(c)),
            ),
        ],
      ),
    );
  }
}

class _AvatarCircle extends StatelessWidget {
  final String url;
  final String token;
  final String name;

  const _AvatarCircle({required this.url, required this.token, required this.name});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return ClipOval(
      child: SizedBox(
        width: 44,
        height: 44,
        child: Image.network(
          url,
          headers: {'Authorization': 'Bearer $token'},
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _initials(scheme),
        ),
      ),
    );
  }

  Widget _initials(ColorScheme scheme) {
    return Container(
      color: scheme.primary.withValues(alpha: 0.1),
      alignment: Alignment.center,
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: TextStyle(fontSize: 44 * 0.42, fontWeight: FontWeight.w700, color: scheme.primary),
      ),
    );
  }
}

class _PersonaCard extends StatelessWidget {
  final Map<String, dynamic> persona;
  final VoidCallback onTap;

  const _PersonaCard({required this.persona, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final api = context.read<AppState>().api;
    final name = _str(persona, 'name');
    final description = _str(persona, 'description');
    return StudioCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_bool(persona, 'hasAvatar') && api != null)
            _AvatarCircle(
              url: '${api.baseUrl}/api/characters/personas/${_str(persona, 'id')}/avatar',
              token: api.token,
              name: name,
            )
          else
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(Icons.person_outline_rounded, size: 22, color: scheme.primary),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name.isEmpty ? 'Unnamed persona' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (_bool(persona, 'isDefault')) ...[
                      const SizedBox(width: 6),
                      const StatusPill(label: 'Default', color: StudioColors.info),
                    ],
                  ],
                ),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    _shortText(description, 140),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.65)),
                  ),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurface.withValues(alpha: 0.35)),
        ],
      ),
    );
  }
}

class _CharacterCard extends StatelessWidget {
  final Map<String, dynamic> character;
  final VoidCallback onTap;

  const _CharacterCard({required this.character, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final api = context.read<AppState>().api;
    final name = _str(character, 'name');
    final notes = _str(character, 'creatorNotes');
    final description = _str(character, 'description');
    final summary = notes.isNotEmpty ? notes : description;
    return StudioCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_bool(character, 'hasAvatar') && api != null)
            _AvatarCircle(
              url: '${api.baseUrl}/api/characters/${_str(character, 'id')}/avatar',
              token: api.token,
              name: name,
            )
          else
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(Icons.person_outline_rounded, size: 22, color: scheme.primary),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name.isEmpty ? 'Unnamed character' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (_bool(character, 'favorite')) ...[
                      const SizedBox(width: 6),
                      const StatusPill(label: 'Favorite', color: StudioColors.warning),
                    ],
                  ],
                ),
                if (summary.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    _shortText(summary, 140),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.65)),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  [
                    if (_str(character, 'creator').isNotEmpty) _str(character, 'creator'),
                    if (_num(character, 'chatCount') != null) '${_num(character, 'chatCount')} chats',
                    if (character['tags'] is List && (character['tags'] as List).isNotEmpty)
                      (character['tags'] as List).map((e) => e.toString()).join(', '),
                  ].join('   ·   '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.45)),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurface.withValues(alpha: 0.35)),
        ],
      ),
    );
  }
}

class _PersonaSheet extends StatelessWidget {
  final Map<String, dynamic> persona;
  final Future<void> Function() onDelete;

  const _PersonaSheet({required this.persona, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final description = _str(persona, 'description');
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _str(persona, 'name').isEmpty ? 'Unnamed persona' : _str(persona, 'name'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          KVRow('Default', _bool(persona, 'isDefault') ? 'Yes' : 'No'),
          if (_str(persona, 'characterId').isNotEmpty) KVRow('Character ID', _str(persona, 'characterId')),
          KVRow('Created', _dateText(persona, 'createdAt')),
          KVRow('Updated', _dateText(persona, 'updatedAt')),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('Description', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(description, style: TextStyle(fontSize: 13, height: 1.45, color: scheme.onSurface.withValues(alpha: 0.8))),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Delete persona'),
              style: OutlinedButton.styleFrom(foregroundColor: StudioColors.danger),
            ),
          ),
        ],
      ),
    );
  }
}

class _CharacterSheet extends StatelessWidget {
  final Map<String, dynamic> character;
  final Future<void> Function() onDelete;
  final Future<void> Function() onDuplicate;

  const _CharacterSheet({required this.character, required this.onDelete, required this.onDuplicate});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final description = _str(character, 'description');
    final tags = character['tags'] is List ? (character['tags'] as List).map((e) => e.toString()).toList() : <String>[];
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _str(character, 'name').isEmpty ? 'Unnamed character' : _str(character, 'name'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          KVRow('Creator', _str(character, 'creator').isEmpty ? '—' : _str(character, 'creator')),
          KVRow('Version', _str(character, 'characterVersion').isEmpty ? '—' : _str(character, 'characterVersion')),
          KVRow('Talkativeness', _num(character, 'talkativeness') != null ? _num(character, 'talkativeness')!.toStringAsFixed(2) : '—'),
          KVRow('Favorite', _bool(character, 'favorite') ? 'Yes' : 'No'),
          KVRow('Chats', _num(character, 'chatCount') != null ? '${_num(character, 'chatCount')}' : '—'),
          if (tags.isNotEmpty) KVRow('Tags', tags.join(', ')),
          KVRow('Created', _dateText(character, 'createdAt')),
          KVRow('Updated', _dateText(character, 'updatedAt')),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('Description', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(description, style: TextStyle(fontSize: 13, height: 1.45, color: scheme.onSurface.withValues(alpha: 0.8))),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onDuplicate,
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('Duplicate'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Delete'),
                  style: OutlinedButton.styleFrom(foregroundColor: StudioColors.danger),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NewCharacterSheet extends StatefulWidget {
  final Future<void> Function(String name) onCreated;

  const _NewCharacterSheet({required this.onCreated});

  @override
  State<_NewCharacterSheet> createState() => _NewCharacterSheetState();
}

class _NewCharacterSheetState extends State<_NewCharacterSheet> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _busy) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.createCharacter(name: name, description: _description.text);
      if (!mounted) return;
      final cb = widget.onCreated;
      Navigator.of(context).pop();
      cb(name);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is StudioApiException ? e.message : 'Create failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('New character', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Name'),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _description,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Description (optional)', alignLabelWithHint: true),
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
                  : const Text('Create character'),
            ),
          ),
        ],
      ),
    );
  }
}
