import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/model_picker.dart';
import 'chat_thread_page.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with AutomaticKeepAliveClientMixin {
  List<ChatThread> _threads = [];
  List<ModelInfo> _models = [];
  bool _loading = true;
  String? _error;
  String _filter = '';
  bool _showArchived = false;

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
      setState(() {
        _loading = false;
        _error = 'Not connected';
      });
      return;
    }
    try {
      final results = await Future.wait([api.threads(), api.models()]);
      if (!mounted) return;
      setState(() {
        _threads = results[0] as List<ChatThread>;
        _models = results[1] as List<ModelInfo>;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _openThread(ChatThread? t) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatThreadPage(thread: t),
    ));
    _refresh();
  }

  Future<void> _rename(ChatThread t) async {
    final controller = TextEditingController(text: t.title);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Rename chat'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await context.read<AppState>().api!.renameThread(t.id, name);
      t.title = name;
      setState(() {});
    } catch (e) {
      if (mounted) toast(context, 'Rename failed: $e');
    }
  }

  Future<void> _delete(ChatThread t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete chat?'),
        content: Text('“${t.title}” and its messages will be removed from the Studio server.'),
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
    if (ok != true) return;
    try {
      await context.read<AppState>().api!.deleteThread(t.id);
      setState(() => _threads.removeWhere((x) => x.id == t.id));
    } catch (e) {
      if (mounted) toast(context, 'Delete failed: $e');
    }
  }

  Future<void> _toggleArchive(ChatThread t) async {
    try {
      await context.read<AppState>().api!.setArchived(t.id, !t.archived);
      setState(() => t.archived = !t.archived);
      if (mounted) toast(context, t.archived ? 'Chat archived' : 'Chat restored');
    } catch (e) {
      if (mounted) toast(context, 'Archive failed: $e');
    }
  }

  Future<void> _fork(ChatThread t) async {
    try {
      await context.read<AppState>().api!.forkThread(t.id);
      if (mounted) toast(context, 'Chat forked');
      _refresh();
    } catch (e) {
      if (mounted) toast(context, 'Fork failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = context.colors;
    final loaded = _models.where((m) => m.loaded).toList();
    final archivedCount = _threads.where((t) => t.archived).length;
    final shown = _threads.where((t) {
      if (t.archived != _showArchived) return false;
      if (_filter.trim().isEmpty) return true;
      return t.title.toLowerCase().contains(_filter.toLowerCase());
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chat'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: () => _openThread(null),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New chat'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 12)),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            LoadedModelStrip(models: _models, onTap: () => _openThread(null)),
            if (loaded.isEmpty && !_loading && _error == null)
              StudioCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, size: 19, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'No local model is loaded. Load one on the Models tab, or pick a provider model inside a chat.',
                        style: TextStyle(fontSize: 12.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.7)),
                      ),
                    ),
                  ],
                ),
              ),
            if (_threads.length > 2) ...[
              const SizedBox(height: 10),
              TextField(
                onChanged: (v) => setState(() => _filter = v),
                decoration: const InputDecoration(
                  hintText: 'Search chats',
                  prefixIcon: Icon(Icons.search_rounded, size: 20),
                  isDense: true,
                ),
              ),
            ],
            if (archivedCount > 0) ...[
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: [
                  const ButtonSegment(value: false, label: Text('Active'), icon: Icon(Icons.forum_outlined, size: 15)),
                  ButtonSegment(value: true, label: Text('Archived ($archivedCount)'), icon: const Icon(Icons.archive_outlined, size: 15)),
                ],
                selected: {_showArchived},
                onSelectionChanged: (v) => setState(() => _showArchived = v.first),
              ),
            ],
            SectionHeader(_showArchived ? 'Archived chats' : 'Recent chats'),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              ErrorBox(_error!, onRetry: _refresh)
            else if (shown.isEmpty)
              EmptyState(
                icon: Icons.forum_rounded,
                title: _threads.isEmpty ? 'No chats yet' : _showArchived ? 'No archived chats' : 'No matches',
                message: _threads.isEmpty ? 'Start a conversation with a local model.' : null,
                action: _threads.isEmpty
                    ? FilledButton.icon(
                        onPressed: () => _openThread(null),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('New chat'),
                      )
                    : null,
              )
            else
              for (final t in shown)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: StudioCard(
                    onTap: () => _openThread(t),
                    padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.11),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(Icons.chat_bubble_outline_rounded, size: 18, color: scheme.primary),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                [
                                  if (t.modelId.isNotEmpty) _prettyModel(t.modelId),
                                  Fmt.relTime(t.updatedAtDate),
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.52)),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuButton<String>(
                          icon: Icon(Icons.more_vert_rounded, size: 19, color: scheme.onSurface.withValues(alpha: 0.45)),
                          onSelected: (v) {
                            if (v == 'rename') _rename(t);
                            if (v == 'fork') _fork(t);
                            if (v == 'archive') _toggleArchive(t);
                            if (v == 'delete') _delete(t);
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'rename',
                              child: Row(children: [Icon(Icons.edit_outlined, size: 18), SizedBox(width: 10), Text('Rename')]),
                            ),
                            const PopupMenuItem(
                              value: 'fork',
                              child: Row(children: [Icon(Icons.fork_right_rounded, size: 18), SizedBox(width: 10), Text('Fork')]),
                            ),
                            PopupMenuItem(
                              value: 'archive',
                              child: Row(children: [
                                Icon(t.archived ? Icons.unarchive_outlined : Icons.archive_outlined, size: 18),
                                const SizedBox(width: 10),
                                Text(t.archived ? 'Restore' : 'Archive'),
                              ]),
                            ),
                            const PopupMenuItem(
                              value: 'delete',
                              child: Row(children: [
                                Icon(Icons.delete_outline_rounded, size: 18, color: StudioColors.danger),
                                SizedBox(width: 10),
                                Text('Delete'),
                              ]),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

String _prettyModel(String id) {
  // Studio stores some ids as external::<host>::<model>
  final parts = id.split('::');
  final leaf = parts.last;
  return leaf.length > 34 ? '${leaf.substring(0, 32)}…' : leaf;
}
