import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Extra Library calls, built on [StudioApi]'s public verbs.
extension LibraryApi on StudioApi {
  /// GET /api/library -> {items: [...], folders: [...], disk: {...}}
  Future<Map<String, dynamic>> fetchLibrary() async {
    final j = await get('/api/library');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// POST /api/library/items/delete with body {id}.
  Future<void> deleteLibraryItem(String id) async {
    await post('/api/library/items/delete', {'id': id});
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

/// Human label for an item's kind, from its contentType (id prefix as fallback).
String _itemType(Map<String, dynamic> m) {
  final ct = _str(m, 'contentType');
  if (ct.startsWith('image/')) return 'Image';
  if (ct.startsWith('video/')) return 'Video';
  if (ct.startsWith('audio/')) return 'Audio';
  if (ct == 'application/x-unsloth-model') return 'Model';
  if (ct.isNotEmpty) return ct;
  final prefix = _str(m, 'id').split(':').first;
  return prefix.isEmpty ? 'File' : prefix;
}

IconData _itemIcon(String type) {
  switch (type) {
    case 'Image':
      return Icons.image_outlined;
    case 'Video':
      return Icons.videocam_outlined;
    case 'Audio':
      return Icons.audiotrack_outlined;
    case 'Model':
      return Icons.memory_outlined;
    default:
      return Icons.insert_drive_file_outlined;
  }
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _items = [];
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
      final j = await api.fetchLibrary();
      if (!mounted) return;
      final raw = j['items'];
      final out = <Map<String, dynamic>>[];
      if (raw is List) {
        for (final e in raw) {
          if (e is Map) out.add(Map<String, dynamic>.from(e));
        }
      }
      setState(() {
        _items = out;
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

  List<Map<String, dynamic>> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((m) {
      return _str(m, 'name').toLowerCase().contains(q) ||
          _str(m, 'fileName').toLowerCase().contains(q) ||
          _str(m, 'contentType').toLowerCase().contains(q) ||
          _str(m, 'id').toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _openDetail(Map<String, dynamic> item) async {
    final api = context.read<AppState>().api!;
    final id = _str(item, 'id');
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _LibraryDetailSheet(
        item: item,
        onDelete: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Delete this item?'),
              content: Text('${_str(item, 'name')} will be removed from the library. This cannot be undone.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
              ],
            ),
          );
          if (ok != true || !mounted) return;
          try {
            await api.deleteLibraryItem(id);
            if (!mounted) return;
            Navigator.of(context).pop();
            toast(context, 'Deleted ${_str(item, 'name')}');
            await _refresh();
          } catch (e) {
            if (!mounted) return;
            toast(context, e is StudioApiException ? e.message : 'Delete failed: $e');
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Library')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'Search library…',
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
    final shown = _filtered;
    if (_items.isEmpty) {
      return EmptyState(
        icon: Icons.folder_open_outlined,
        title: 'Library is empty',
        message: 'Generated media and files you save to the library will show up here.',
        action: FilledButton(onPressed: _refresh, child: const Text('Refresh')),
      );
    }
    if (shown.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: 'No matches',
        message: 'Nothing in the library matches “$_query”.',
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 0.82,
        ),
        itemCount: shown.length,
        itemBuilder: (context, i) => _LibraryCard(item: shown[i], onTap: () => _openDetail(shown[i])),
      ),
    );
  }
}

class _LibraryCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final VoidCallback onTap;

  const _LibraryCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final api = context.read<AppState>().api;
    final type = _itemType(item);
    final name = _str(item, 'name');
    final size = _num(item, 'sizeBytes');
    final created = _msDate(item, 'createdAt');
    final showThumb = (type == 'Image' || type == 'Video') && api != null;
    return StudioCard(
      onTap: onTap,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: SizedBox(
              height: 104,
              width: double.infinity,
              child: showThumb
                  ? Image.network(
                      '${api.baseUrl}/api/library/items/thumbnail?id=${Uri.encodeQueryComponent(_str(item, 'id'))}',
                      headers: {'Authorization': 'Bearer ${api.token}'},
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _thumbFallback(scheme, type),
                    )
                  : _thumbFallback(scheme, type),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(11, 9, 11, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? 'Untitled' : name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.25),
                ),
                const SizedBox(height: 5),
                Text(
                  [
                    type,
                    if (size != null) Fmt.bytes(size),
                    if (created != null) Fmt.relTime(created),
                  ].join('  ·  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
                if (_bool(item, 'favorite')) ...[
                  const SizedBox(height: 5),
                  const StatusPill(label: 'Favorite', color: StudioColors.warning),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _thumbFallback(ColorScheme scheme, String type) {
    return Container(
      color: scheme.primary.withValues(alpha: 0.08),
      alignment: Alignment.center,
      child: Icon(_itemIcon(type), size: 34, color: scheme.primary.withValues(alpha: 0.7)),
    );
  }
}

class _LibraryDetailSheet extends StatelessWidget {
  final Map<String, dynamic> item;
  final Future<void> Function() onDelete;

  const _LibraryDetailSheet({required this.item, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final media = item['media'] is Map ? Map<String, dynamic>.from(item['media'] as Map) : <String, dynamic>{};
    final audio = item['audio'] is Map ? Map<String, dynamic>.from(item['audio'] as Map) : <String, dynamic>{};
    final duration = _num(media, 'durationS') ?? _num(audio, 'durationS');
    final size = _num(item, 'sizeBytes');
    final model = _str(audio, 'model').isNotEmpty ? _str(audio, 'model') : _str(item, 'model');
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _str(item, 'name').isEmpty ? 'Untitled' : _str(item, 'name'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          KVRow('Type', _itemType(item)),
          KVRow('Size', size != null ? Fmt.bytes(size) : '—'),
          if (duration != null) KVRow('Duration', Fmt.duration(duration)),
          if (model.isNotEmpty) KVRow('Model', model),
          if (_str(media, 'prompt').isNotEmpty) KVRow('Prompt', _str(media, 'prompt')),
          KVRow('Source', _str(item, 'source').isEmpty ? '—' : _str(item, 'source')),
          KVRow('File', _str(item, 'fileName').isEmpty ? '—' : _str(item, 'fileName')),
          KVRow('Created', _dateText(item, 'createdAt')),
          KVRow('Updated', _dateText(item, 'updatedAt')),
          KVRow('Favorite', _bool(item, 'favorite') ? 'Yes' : 'No'),
          KVRow('Archived', _bool(item, 'archived') ? 'Yes' : 'No'),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Delete item'),
              style: OutlinedButton.styleFrom(foregroundColor: StudioColors.danger),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Deleting removes the item from the library on the server.',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
        ],
      ),
    );
  }
}
