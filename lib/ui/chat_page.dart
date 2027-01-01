import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/chat_run.dart';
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
  /// 0 = all chats, 1 = active only, 2 = archived only.
  /// Studio auto-archives threads when it folds them into chat memory, so the
  /// default list shows everything — otherwise threads look like they vanished.
  int _scope = 0;
  final _searchController = TextEditingController();

  @override
  bool get wantKeepAlive => true;

  AppState? _app;
  Set<String> _workingIds = {};
  final ScrollController _listScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _app!.runs.addListener(_onRunsChanged);
    _refresh();
  }

  @override
  void dispose() {
    _app?.runs.removeListener(_onRunsChanged);
    _searchController.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  /// Rebuilds when a reply starts or makes progress, and reloads the list from
  /// the archive when a run finishes so the finished reply is shown.
  void _onRunsChanged() {
    final ids = _app?.runs.activeRuns.map((r) => r.id).toSet() ?? <String>{};
    final finished = _workingIds.difference(ids);
    final started = ids.difference(_workingIds);
    _workingIds = ids;
    if (!mounted) return;
    setState(() {});
    if (started.isNotEmpty && _listScroll.hasClients) {
      // Bring the new "Working now" card into view.
      _listScroll.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
    if (finished.isNotEmpty) _refresh();
  }

  Widget _workingCard(ChatRun run) {
    final scheme = context.colors;
    final paused = run.resumePending;
    final accent = paused ? StudioColors.warning : scheme.primary;
    return StudioCard(
      onTap: () => _openThread(run.thread),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      borderColor: accent.withValues(alpha: 0.38),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: paused
                ? const Icon(Icons.nightlight_round, size: 18, color: StudioColors.warning)
                : CircularProgressIndicator(strokeWidth: 2.4, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  run.thread.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    StatusPill(label: paused ? 'Paused' : 'Working', color: accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        run.activity,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.62)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (paused)
            TextButton(
              onPressed: () => run.continueInterrupted(),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              child: const Text('Continue'),
            )
          else
            IconButton(
              icon: const Icon(Icons.stop_circle_outlined, size: 22),
              tooltip: 'Stop',
              visualDensity: VisualDensity.compact,
              onPressed: () => run.stop(),
            ),
        ],
      ),
    );
  }

  Future<void> _refresh() async {
    final app = context.read<AppState>();
    final api = app.api;
    // The on-device archive loads instantly and never depends on the network.
    final local = await app.chatStore.threads();
    if (mounted && local.isNotEmpty) {
      setState(() {
        _threads = local;
        _loading = false;
        _error = null;
      });
    }
    if (api == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = local.isEmpty ? 'Not connected' : null;
        });
      }
      return;
    }
    try {
      final results = await Future.wait([api.threads(), api.models()]);
      if (!mounted) return;
      final merged = _mergeThreads(local, results[0] as List<ChatThread>);
      setState(() {
        _threads = merged;
        _models = results[1] as List<ModelInfo>;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // Server unreachable: keep showing the local archive instead of an error.
        _error = _threads.isEmpty ? e.toString() : null;
      });
    }
  }

  /// Server threads plus local-only ones; on a shared id the newer copy wins.
  List<ChatThread> _mergeThreads(List<ChatThread> local, List<ChatThread> server) {
    final byId = <String, ChatThread>{for (final t in local) t.id: t};
    for (final s in server) {
      final l = byId[s.id];
      if (l == null || s.updatedAt > l.updatedAt) byId[s.id] = s;
    }
    final out = byId.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<void> _openThread(ChatThread? t) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatThreadPage(thread: t),
    ));
    _refresh();
  }

  Future<void> _rename(ChatThread t) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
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
    if (!mounted) return;
    if (name == null || name.isEmpty) return;
    try {
      final store = context.read<AppState>().chatStore;
      await api.renameThread(t.id, name);
      t.title = name;
      await store.saveMeta(t);
      setState(() {});
    } catch (e) {
      if (mounted) toast(context, 'Rename failed: $e');
    }
  }

  Future<void> _delete(ChatThread t) async {
    final app = context.read<AppState>();
    final api = app.api;
    if (api == null) return;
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
    String? serverErr;
    try {
      await api.deleteThread(t.id);
    } catch (e) {
      serverErr = e.toString();
    }
    // The device copy goes regardless, so the row disappears from the list.
    await app.chatStore.delete(t.id);
    if (!mounted) return;
    setState(() => _threads.removeWhere((x) => x.id == t.id));
    if (serverErr != null) toast(context, 'Removed on this device; server copy not deleted');
  }

  Future<void> _toggleArchive(ChatThread t) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final store = context.read<AppState>().chatStore;
      await api.setArchived(t.id, !t.archived);
      t.archived = !t.archived;
      await store.saveMeta(t);
      setState(() {});
      if (mounted) toast(context, t.archived ? 'Chat archived' : 'Chat restored');
    } catch (e) {
      if (mounted) toast(context, 'Archive failed: $e');
    }
  }

  Future<void> _fork(ChatThread t) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      await api.forkThread(t.id);
      if (mounted) toast(context, 'Chat forked');
      _refresh();
    } catch (e) {
      if (mounted) toast(context, 'Fork failed: $e');
    }
  }

  void _showThreadActions(ChatThread t) {
    showStudioSheet<void>(
      context: context,
      scroll: true,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Rename'),
            onTap: () {
              Navigator.pop(ctx);
              _rename(t);
            },
          ),
          ListTile(
            leading: const Icon(Icons.fork_right_rounded),
            title: const Text('Fork'),
            onTap: () {
              Navigator.pop(ctx);
              _fork(t);
            },
          ),
          ListTile(
            leading: Icon(t.archived ? Icons.unarchive_outlined : Icons.archive_outlined),
            title: Text(t.archived ? 'Unarchive' : 'Archive'),
            onTap: () {
              Navigator.pop(ctx);
              _toggleArchive(t);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded, color: StudioColors.danger),
            title: const Text('Delete', style: TextStyle(color: StudioColors.danger)),
            onTap: () {
              Navigator.pop(ctx);
              _delete(t);
            },
          ),
        ],
      ),
    );
  }

  String _dayGroup(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final age = today.difference(day).inDays;
    if (age <= 0) return 'Today';
    if (age == 1) return 'Yesterday';
    if (age <= 6) return 'This week';
    return 'Earlier';
  }

  IconData _modelIcon(ChatThread t) {
    final type = t.modelType.toLowerCase();
    if (type.contains('external') || t.modelId.startsWith('external::')) {
      return Icons.auto_awesome_rounded;
    }
    if (type.contains('tune') || type.contains('lora') || type.contains('fine')) {
      return Icons.tune_rounded;
    }
    return Icons.smart_toy_rounded;
  }

  Widget _threadCard(ChatThread t) {
    final scheme = context.colors;
    final modelLabel = t.modelId.isEmpty ? null : _prettyModel(t.modelId);
    return GestureDetector(
      onLongPress: () => _showThreadActions(t),
      child: StudioCard(
        onTap: () => _openThread(t),
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_modelIcon(t), size: 20, color: scheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                        ),
                      ),
                      if (t.archived) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: 'Archived (Studio folds older chats into memory)',
                          child: Icon(Icons.archive_outlined, size: 14, color: scheme.onSurface.withValues(alpha: 0.45)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (modelLabel != null) ...[
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              modelLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface.withValues(alpha: 0.65),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        Fmt.relTime(t.updatedAtDate),
                        style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.52)),
                      ),
                      if (t.archived) ...[
                        const SizedBox(width: 6),
                        const StatusPill(label: 'Archived', color: StudioColors.warning),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.more_horiz_rounded, size: 20, color: scheme.onSurface.withValues(alpha: 0.45)),
              onPressed: () => _showThreadActions(t),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = context.colors;
    final appState = context.watch<AppState>();
    final offline = appState.api == null || !appState.connected;
    final loaded = _models.where((m) => m.loaded).toList();
    final archivedCount = _threads.where((t) => t.archived).length;
    final runs = appState.runs.activeRuns;
    final workingIds = {for (final r in runs) r.id};
    // Threads with a live run sit in the "Working now" section instead of the
    // date groups, so nothing is listed twice.
    final shown = _threads.where((t) {
      if (workingIds.contains(t.id)) return false;
      if (_scope == 1 && t.archived) return false;
      if (_scope == 2 && !t.archived) return false;
      if (_filter.trim().isEmpty) return true;
      return t.title.toLowerCase().contains(_filter.toLowerCase());
    }).toList();

    final groups = <String, List<ChatThread>>{};
    for (final t in shown) {
      groups.putIfAbsent(_dayGroup(t.updatedAtDate), () => []).add(t);
    }

    final activeCount = _threads.where((t) => !t.archived).length;
    final total = _threads.length;
    final String subtitle;
    if (_loading) {
      subtitle = 'Loading chats…';
    } else if (offline) {
      subtitle = total == 0 ? 'Offline' : '$total saved · offline';
    } else if (total == 0) {
      subtitle = 'Your Studio chats';
    } else {
      final parts = <String>['$total ${total == 1 ? 'conversation' : 'conversations'}'];
      if (archivedCount > 0) parts.add('$archivedCount archived');
      subtitle = parts.join(' · ');
    }

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            controller: _listScroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              // Branded in-body header.
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const StudioMark(size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'UNSLOTH STUDIO',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: scheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Chat',
                          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.4),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: () => _openThread(null),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New chat'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                  ),
                ],
              ),
              if (runs.isNotEmpty) ...[
                const SizedBox(height: 14),
                SectionHeader('Working now', trailing: '${runs.length}'),
                for (final r in runs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _workingCard(r),
                  ),
              ],
              if (offline && !_loading && _error == null) ...[
                const SizedBox(height: 14),
                StudioCard(
                  padding: const EdgeInsets.all(12),
                  color: StudioColors.warning.withValues(alpha: 0.08),
                  borderColor: StudioColors.warning.withValues(alpha: 0.25),
                  child: Row(
                    children: [
                      const Icon(Icons.wifi_off_rounded, size: 18, color: StudioColors.warning),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'You’re offline. Chats will refresh when the Studio server is reachable.',
                          style: TextStyle(fontSize: 12.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.7)),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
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
              const SizedBox(height: 14),
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _filter = v),
                decoration: InputDecoration(
                  hintText: 'Search chats',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _filter.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _filter = '');
                          },
                        ),
                  isDense: true,
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: scheme.outlineVariant),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: scheme.outlineVariant),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: scheme.primary, width: 1.6),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<int>(
                segments: [
                  ButtonSegment(
                    value: 0,
                    label: Text('All (${_threads.length})'),
                    icon: const Icon(Icons.all_inbox_outlined, size: 15),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text('Active ($activeCount)'),
                    icon: const Icon(Icons.forum_outlined, size: 15),
                  ),
                  ButtonSegment(
                    value: 2,
                    label: Text(archivedCount > 0 ? 'Archived ($archivedCount)' : 'Archived'),
                    icon: const Icon(Icons.archive_outlined, size: 15),
                  ),
                ],
                selected: {_scope},
                onSelectionChanged: (v) => setState(() => _scope = v.first),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                ErrorBox(_error!, onRetry: _refresh)
              else if (shown.isEmpty)
                if (_threads.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const StudioMark(size: 64),
                        const SizedBox(height: 16),
                        const Text('No chats yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text(
                          'Start a conversation with a local model.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.6)),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => _openThread(null),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('New chat'),
                        ),
                      ],
                    ),
                  )
                else if (_filter.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: Text(
                        'No chats match “$_filter”',
                        style: TextStyle(fontSize: 13.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                      ),
                    ),
                  )
                else
                  EmptyState(
                    icon: _scope == 2 ? Icons.archive_outlined : Icons.forum_rounded,
                    title: _scope == 2 ? 'No archived chats' : 'No active chats',
                  )
              else
                for (final entry in groups.entries) ...[
                  SectionHeader(entry.key, trailing: '${entry.value.length}'),
                  for (final t in entry.value)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _threadCard(t),
                    ),
                ],
            ],
          ),
        ),
      ),
    );
  }
}

String _prettyModel(String id) {
  // Studio stores some ids as external::<host>::<model>
  final leaf = id.contains('::') ? id.split('::').last : id.split('/').last;
  var decoded = leaf;
  try {
    decoded = Uri.decodeComponent(leaf);
  } catch (_) {}
  return decoded.length > 30 ? '${decoded.substring(0, 28)}…' : decoded;
}
