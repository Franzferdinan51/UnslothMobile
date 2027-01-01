import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/chat_store.dart';
import '../core/chat_run.dart';
import '../core/models.dart';
import '../core/api_client.dart';
import '../core/api_ext_create.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/model_picker.dart';
import 'chat_thread_page.dart';
import 'media_save.dart';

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
  List<String> _pinnedIds = const [];
  Set<String> _contentMatchIds = const {};
  Set<String> _localMatchIds = const {};
  Map<String, ThreadPreview> _previews = {};
  Map<String, ThreadPreview> _serverPreviews = {};
  Timer? _searchDebounce;
  bool _pinsBusy = false;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _app!.runs.addListener(_onRunsChanged);
    _refresh();
    _loadPins();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _app?.runs.removeListener(_onRunsChanged);
    _searchController.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  Future<void> _loadPins() async {
    final api = _app?.api;
    if (api == null) return;
    try {
      final pins = await api.loadChatPins();
      if (mounted) setState(() => _pinnedIds = pins);
    } catch (_) {
      // Pins unavailable (offline or older server): keep local list order.
    }
  }

  Future<void> _togglePin(ChatThread t) async {
    final api = context.read<AppState>().api;
    if (api == null || _pinsBusy) return;
    final nextPinned = !_pinnedIds.contains(t.id);
    _pinsBusy = true;
    setState(() {
      _pinnedIds = computeNextPins(_pinnedIds, t.id, nextPinned);
    });
    try {
      final authoritative = await api.setChatPinned(t.id, nextPinned);
      if (mounted) setState(() => _pinnedIds = authoritative);
    } on StudioApiException catch (e) {
      if (mounted) {
        setState(() => _pinnedIds = computeNextPins(_pinnedIds, t.id, !nextPinned));
        toast(context, 'Could not update pin: ${e.message}');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _pinnedIds = computeNextPins(_pinnedIds, t.id, !nextPinned));
        toast(context, 'Pin sync failed — check connection');
      }
    } finally {
      _pinsBusy = false;
    }
  }

  void _onSearchChanged(String v) {
    setState(() => _filter = v);
    _searchDebounce?.cancel();
    final q = v.trim();
    if (q.length < 2) {
      if (_contentMatchIds.isNotEmpty || _localMatchIds.isNotEmpty) {
        setState(() {
          _contentMatchIds = const {};
          _localMatchIds = const {};
        });
      }
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      // Local archive search works offline and answers instantly.
      final store = _app?.chatStore;
      if (store != null) {
        try {
          final local = await store.searchIds(q);
          if (mounted && _filter.trim() == q) {
            setState(() => _localMatchIds = local);
          }
        } catch (_) {}
      }
      final api = _app?.api;
      if (api == null) return;
      try {
        final ids = await api.searchChatMessageThreadIds(q);
        if (mounted && _filter.trim() == q) {
          setState(() => _contentMatchIds = ids);
        }
      } catch (_) {
        // Search endpoint unavailable: title filter still works.
      }
    });
  }

  Future<void> _exportThread(ChatThread t) async {
    final api = context.read<AppState>().api;
    if (api == null) {
      toast(context, 'Connect to Studio to export this chat');
      return;
    }
    try {
      final msgs = await api.messages(t.id);
      if (!mounted) return;
      final md = buildChatMarkdown(t, msgs);
      showStudioSheet<void>(
        context: context,
        builder: (ctx) => SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.76,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 6, 18, 8),
                child: Text('Export chat transcript', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: SelectableText(md, style: const TextStyle(fontSize: 12.5, height: 1.4, fontFamily: 'monospace')),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 22),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copy Markdown'),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: md));
                          toast(context, 'Markdown copied to clipboard');
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        label: const Text('Save .md'),
                        onPressed: () async {
                          final safe = t.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
                          final name = '${safe.isEmpty ? 'chat' : safe}.md';
                          await saveMediaBytesDirect(ctx, bytes: Uint8List.fromList(md.codeUnits), fileName: name, mimeType: 'text/markdown');
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    } on StudioApiException catch (e) {
      if (mounted) toast(context, 'Export failed: ${e.message}');
    } catch (e) {
      if (mounted) toast(context, 'Export failed: $e');
    }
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
    final previews = await app.chatStore.previews();
    if (mounted) {
      setState(() => _previews = previews);
      if (local.isNotEmpty) {
        setState(() {
          _threads = local;
          _loading = false;
          _error = null;
        });
      }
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
      _loadServerPreviews(api, merged);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // Server unreachable: keep showing the local archive instead of an error.
        _error = _threads.isEmpty ? e.toString() : null;
      });
    }
  }

  ThreadPreview? _previewFor(ChatThread t) => _previews[t.id] ?? _serverPreviews[t.id];

  /// Message counts for every server thread + one-line previews for the newest
  /// threads that have no local archive yet (Studio serves both in batch).
  Future<void> _loadServerPreviews(StudioApi api, List<ChatThread> threads) async {
    if (threads.isEmpty) return;
    try {
      final counts = await api.chatMessageCounts([for (final t in threads) t.id]);
      if (!mounted) return;
      setState(() {
        for (final t in _threads) {
          final c = counts[t.id];
          if (c != null) t.messageCount = c;
        }
      });
      final need = [
        for (final t in threads.take(15))
          if (!_previews.containsKey(t.id) && !_serverPreviews.containsKey(t.id)) t.id,
      ];
      if (need.isEmpty) return;
      final previews = await api.chatThreadPreviews(need);
      if (!mounted || previews.isEmpty) return;
      setState(() => _serverPreviews = {..._serverPreviews, ...previews});
    } catch (_) {
      // Counts and previews are a nicety; the list works without them.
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
            leading: Icon(_pinnedIds.contains(t.id) ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                color: _pinnedIds.contains(t.id) ? Theme.of(ctx).colorScheme.primary : null),
            title: Text(_pinnedIds.contains(t.id) ? 'Unpin' : 'Pin to top'),
            onTap: () {
              Navigator.pop(ctx);
              _togglePin(t);
            },
          ),
          ListTile(
            leading: const Icon(Icons.ios_share_rounded),
            title: const Text('Export transcript'),
            onTap: () {
              Navigator.pop(ctx);
              _exportThread(t);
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
    final localPreview = _previews[t.id];
    final preview = localPreview ?? _serverPreviews[t.id];
    final count = (localPreview?.count ?? 0) > 0
        ? localPreview!.count
        : (t.messageCount > 0 ? t.messageCount : (preview?.count ?? 0));
    final card = _threadCardBody(t, scheme, modelLabel, preview, count);
    return Dismissible(
      key: ValueKey('swipe-${t.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: (t.archived ? scheme.primary : StudioColors.warning).withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(t.archived ? 'Restore' : 'Archive',
                style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.75))),
            const SizedBox(width: 8),
            Icon(t.archived ? Icons.unarchive_outlined : Icons.archive_outlined, size: 20,
                color: scheme.onSurface.withValues(alpha: 0.7)),
          ],
        ),
      ),
      confirmDismiss: (_) async {
        await _toggleArchive(t);
        return false; // the list rebuilds itself from state
      },
      child: card,
    );
  }

  Widget _threadCardBody(ChatThread t, ColorScheme scheme, String? modelLabel, ThreadPreview? preview, int count) {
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
                  if (preview != null && preview.text.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      preview.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.62)),
                    ),
                  ],
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (modelLabel != null) ...[
                        Flexible(
                          flex: 2,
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
                      Flexible(
                        child: Text(
                          '${Fmt.relTime(t.updatedAtDate)}${count > 0 ? ' · $count msg${count == 1 ? '' : 's'}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.52)),
                        ),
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
              tooltip: _pinnedIds.contains(t.id) ? 'Unpin chat' : 'Pin chat',
              icon: Icon(
                _pinnedIds.contains(t.id) ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                size: 19,
                color: _pinnedIds.contains(t.id) ? scheme.primary : scheme.onSurface.withValues(alpha: 0.35),
              ),
              onPressed: () => _togglePin(t),
              visualDensity: VisualDensity.compact,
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
      final needle = _filter.toLowerCase();
      return t.title.toLowerCase().contains(needle) ||
          _contentMatchIds.contains(t.id) ||
          _localMatchIds.contains(t.id) ||
          (_previewFor(t)?.text.toLowerCase().contains(needle) ?? false);
    }).toList();

    final pinnedSet = _pinnedIds.toSet();
    final pinnedShown = shown.where((t) => pinnedSet.contains(t.id)).toList();
    final unpinnedShown = shown.where((t) => !pinnedSet.contains(t.id)).toList();
    final groups = <String, List<ChatThread>>{};
    if (pinnedShown.isNotEmpty) {
      groups['Pinned'] = sortPinnedFirst(pinnedShown, _pinnedIds, (t) => t.id);
    }
    for (final t in unpinnedShown) {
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
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: 'Search titles & messages (works offline)…',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _filter.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchDebounce?.cancel();
                            _searchController.clear();
                            setState(() {
                              _filter = '';
                              _contentMatchIds = const {};
                            });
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
              if (_filter.trim().length >= 2 && _contentMatchIds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 4),
                  child: Text('Includes message-content matches in ${_contentMatchIds.length} chat(s)',
                      style: TextStyle(fontSize: 11.5, color: scheme.primary)),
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
