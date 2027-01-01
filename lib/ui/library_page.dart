import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../core/api_client.dart';
import '../core/api_ext_media.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'media_save.dart';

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
  String _kindFilter = 'all';
  bool _favoritesOnly = false;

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
    var out = _items;
    if (_kindFilter != 'all') {
      out = out.where((m) => libraryKindOf(m) == _kindFilter).toList();
    }
    if (_favoritesOnly) {
      out = out.where((m) => _bool(m, 'favorite')).toList();
    }
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return out;
    return out.where((m) {
      final media = m['media'] is Map ? Map<String, dynamic>.from(m['media'] as Map) : <String, dynamic>{};
      final audio = m['audio'] is Map ? Map<String, dynamic>.from(m['audio'] as Map) : <String, dynamic>{};
      return _str(m, 'name').toLowerCase().contains(q) ||
          _str(m, 'fileName').toLowerCase().contains(q) ||
          _str(m, 'contentType').toLowerCase().contains(q) ||
          _str(m, 'id').toLowerCase().contains(q) ||
          _str(media, 'prompt').toLowerCase().contains(q) ||
          _str(audio, 'model').toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _openDetail(Map<String, dynamic> item) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    final id = _str(item, 'id');
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _LibraryDetailSheet(
        item: item,
        onToggleFavorite: (bool fav) async {
          await api.patchLibraryItem(id: id, favorite: fav);
          if (!mounted) return;
          await _refresh();
        },
        onPreview: () => _openPreview(item),
        onSave: () => saveMediaBytes(
          context,
          api,
          url: _str(item, 'fileUrl'),
          fileName: _str(item, 'fileName').isEmpty ? '$id.bin' : _str(item, 'fileName'),
          mimeType: _str(item, 'contentType').isEmpty ? 'application/octet-stream' : _str(item, 'contentType'),
        ),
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

  Future<void> _openPreview(Map<String, dynamic> item) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    await showStudioSheet<void>(
      scroll: true,
      isScrollControlled: true,
      context: context,
      builder: (_) => _LibraryPreviewSheet(item: item),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (id, label) in const [
                  ('all', 'All'),
                  ('image', 'Images'),
                  ('video', 'Videos'),
                  ('audio', 'Audio'),
                  ('other', 'Other'),
                ])
                  FilterChip(
                    label: Text(label),
                    selected: _kindFilter == id,
                    onSelected: (_) => setState(() => _kindFilter = id),
                  ),
                FilterChip(
                  label: const Text('Favorites'),
                  selected: _favoritesOnly,
                  onSelected: (v) => setState(() => _favoritesOnly = v),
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

class _LibraryDetailSheet extends StatefulWidget {
  final Map<String, dynamic> item;
  final Future<void> Function() onDelete;
  final Future<void> Function(bool fav) onToggleFavorite;
  final Future<void> Function() onPreview;
  final Future<void> Function() onSave;

  const _LibraryDetailSheet({
    required this.item,
    required this.onDelete,
    required this.onToggleFavorite,
    required this.onPreview,
    required this.onSave,
  });

  @override
  State<_LibraryDetailSheet> createState() => _LibraryDetailSheetState();
}

class _LibraryDetailSheetState extends State<_LibraryDetailSheet> {
  late bool _favorite = _bool(widget.item, 'favorite');
  bool _busy = false;

  Future<void> _toggleFavorite() async {
    final next = !_favorite;
    setState(() {
      _favorite = next; // optimistic
      _busy = true;
    });
    try {
      await widget.onToggleFavorite(next);
    } catch (e) {
      if (mounted) {
        setState(() => _favorite = !next); // rollback
        toast(context, e is StudioApiException ? e.message : 'Could not update favorite: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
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
          Row(
            children: [
              Expanded(
                child: Text(
                  _str(item, 'name').isEmpty ? 'Untitled' : _str(item, 'name'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: Icon(
                  _favorite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: _favorite ? StudioColors.warning : null,
                ),
                tooltip: _favorite ? 'Remove from favorites' : 'Add to favorites',
                onPressed: _busy ? null : _toggleFavorite,
              ),
            ],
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
          KVRow('Favorite', _favorite ? 'Yes' : 'No'),
          KVRow('Archived', _bool(item, 'archived') ? 'Yes' : 'No'),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: widget.onPreview,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Preview'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: widget.onSave,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Save file'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: widget.onDelete,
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

/// In-app preview for a library item: images stream through the thumbnail
/// endpoint, audio/video are fetched with the auth header into a temp file
/// and played locally (external browsers can't send the Authorization header).
class _LibraryPreviewSheet extends StatefulWidget {
  final Map<String, dynamic> item;
  const _LibraryPreviewSheet({required this.item});

  @override
  State<_LibraryPreviewSheet> createState() => _LibraryPreviewSheetState();
}

class _LibraryPreviewSheetState extends State<_LibraryPreviewSheet> {
  final _audio = AudioPlayer();
  VideoPlayerController? _video;
  bool _loading = true;
  String? _error;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    if (api == null) {
      if (mounted) setState(() { _loading = false; _error = 'Not connected'; });
      return;
    }
    final kind = libraryKindOf(widget.item);
    if (kind == 'image') {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final bytes = await api.libraryDownloadBytes(_str(widget.item, 'id'));
      if (!mounted) return;
      final ext = _str(widget.item, 'fileName').contains('.')
          ? _str(widget.item, 'fileName').split('.').last.toLowerCase()
          : (kind == 'video' ? 'mp4' : 'mp3');
      final dir = Directory('${Directory.systemTemp.path}/unsloth_studio');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/preview_${_str(widget.item, 'id')}.$ext');
      await file.writeAsBytes(bytes, flush: true);
      if (kind == 'video') {
        _video = VideoPlayerController.file(file);
        await _video!.initialize();
        await _video!.play();
      } else {
        await _audio.play(DeviceFileSource(file.path));
      }
      if (mounted) setState(() { _loading = false; _playing = true; });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e is StudioApiException ? e.message : '$e'; });
    }
  }

  @override
  void dispose() {
    _audio.dispose();
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppState>().api;
    final kind = libraryKindOf(widget.item);
    if (_loading) return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
    if (_error != null) return ErrorBox(_error!, onRetry: _load);
    if (kind == 'image' && api != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.network(
          '${api.baseUrl}/api/library/items/stream?id=${Uri.encodeQueryComponent(_str(widget.item, 'id'))}',
          headers: {'Authorization': 'Bearer ${api.token}'},
          fit: BoxFit.contain,
          width: double.infinity,
          errorBuilder: (_, _, _) => const SizedBox(
            height: 200,
            child: Center(child: Icon(Icons.broken_image_outlined, size: 40)),
          ),
        ),
      );
    }
    if (kind == 'video' && _video != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: _video!.value.aspectRatio,
              child: VideoPlayer(_video!),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              IconButton(
                icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                onPressed: () {
                  if (_playing) { _video!.pause(); } else { _video!.play(); }
                  setState(() => _playing = !_playing);
                },
              ),
              const Text('Video preview'),
            ],
          ),
        ],
      );
    }
    if (kind == 'audio') {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 36),
            onPressed: () async {
              if (_playing) { await _audio.pause(); } else { await _audio.resume(); }
              if (mounted) setState(() => _playing = !_playing);
            },
          ),
          const Text('Audio preview'),
        ],
      );
    }
    return const Text('Preview is not available for this item type.');
  }
}
