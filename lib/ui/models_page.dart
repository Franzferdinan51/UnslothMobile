import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_ext_models.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class ModelsPage extends StatefulWidget {
  const ModelsPage({super.key});

  @override
  State<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends State<ModelsPage> with AutomaticKeepAliveClientMixin {
  String _instFilter = 'all';
  int _tab = 0;
  List<ModelInfo> _models = [];
  List<StudioProvider> _providers = [];
  List<Map<String, dynamic>> _downloads = [];
  List<Map<String, dynamic>> _cached = [];
  List<Map<String, dynamic>> _results = [];
  bool _loading = true;
  bool _searching = false;
  bool _searched = false;
  String? _error;
  String? _busyId;
  Timer? _poll;
  final _searchController = TextEditingController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refreshQuiet());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshQuiet() async {
    final api = context.read<AppState>().api;
    if (api == null || !mounted) return;
    try {
      var d = await api.activeDownloads();
      // Enrich each active download with the detailed progress endpoint
      // (bytes downloaded / total, speed) when the server reports it.
      if (d.isNotEmpty) {
        final enriched = <Map<String, dynamic>>[];
        for (final entry in d) {
          final repoId = (entry['repo_id'] ?? entry['name'] ?? '').toString();
          if (repoId.isEmpty) {
            enriched.add(entry);
            continue;
          }
          try {
            final p = await api.fetchDownloadProgress(repoId);
            enriched.add(p == null ? entry : {...entry, ...p});
          } catch (_) {
            enriched.add(entry);
          }
        }
        d = enriched;
      }
      if (!mounted) return;
      if (d.isNotEmpty || _downloads.isNotEmpty) setState(() => _downloads = d);
      if (_busyId != null) {
        final m = await api.models();
        if (!mounted) return;
        setState(() => _models = m);
        final busy = m.where((x) => x.id == _busyId).firstOrNull;
        if (busy?.loaded == true) setState(() => _busyId = null);
      }
    } catch (_) {}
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
      final results = await Future.wait([api.models(), api.activeDownloads()]);
      if (!mounted) return;
      setState(() {
        _models = results[0] as List<ModelInfo>;
        _downloads = results[1] as List<Map<String, dynamic>>;
        _loading = false;
        _error = null;
      });
      await _loadProviders();
      await _loadCached();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  /// External providers are best-effort: a failure here must not hide the
  /// installed models, so keep whatever providers we already have.
  Future<void> _loadProviders() async {
    final api = context.read<AppState>().api;
    if (api == null || !mounted) return;
    try {
      final providers = await api.providers();
      if (!mounted) return;
      setState(() => _providers = providers);
    } catch (_) {}
  }

  /// Cached-on-disk models are best-effort: a 404 on this server build
  /// just means the section stays hidden.
  Future<void> _loadCached() async {
    final api = context.read<AppState>().api;
    if (api == null || !mounted) return;
    try {
      final cached = await api.fetchCachedModels();
      if (!mounted) return;
      setState(() => _cached = cached);
    } catch (_) {}
  }

  Future<void> _cancelDownload(String repoId) async {
    final api = context.read<AppState>().api;
    if (api == null || repoId.isEmpty) return;
    try {
      await api.cancelDownload(repoId);
      await _refreshQuiet();
      if (mounted) toast(context, 'Download cancelled');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Cancel failed: $e');
    }
  }

  Future<void> _toggleLoad(ModelInfo m) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      if (m.loaded) {
        final ok = await _confirmUnload(m);
        if (ok != true) return;
        await api.unloadModel(m.id);
        if (!mounted) return;
        toast(context, 'Unloaded ${m.shortName}');
        await _refresh();
      } else {
        setState(() => _busyId = m.id);
        await api.loadModel(m.id);
        if (!mounted) return;
        toast(context, 'Loading ${m.shortName}…');
        // _poll picks up the transition to loaded.
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyId = null);
      toast(context, e is StudioApiException ? e.message : 'Failed: $e');
    }
  }

  Future<bool?> _confirmUnload(ModelInfo m) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unload model?'),
        content: Text('${m.shortName} will be removed from memory. Chats that are generating on it will stop.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Unload')),
        ],
      ),
    );
  }

  Future<void> _search() async {
    final q = _searchController.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _searched = true;
      _results = [];
    });
    try {
      final uri = Uri.parse('https://huggingface.co/api/models').replace(queryParameters: {
        'search': q,
        'limit': '25',
        'sort': 'downloads',
        'direction': '-1',
        'full': 'false',
      });
      final r = await http.get(uri, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 25));
      if (r.statusCode != 200) throw Exception('Hugging Face returned ${r.statusCode}');
      final list = jsonDecode(r.body) as List;
      if (!mounted) return;
      setState(() {
        _results = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _openScanFolders() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _ScanFoldersSheet(api: api),
    );
    if (mounted) _refresh();
  }

  Future<void> _openRepo(Map<String, dynamic> repo) async {
    final id = (repo['id'] ?? '').toString();
    final isGguf = id.toLowerCase().contains('gguf');
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _RepoSheet(
        repoId: id,
        meta: repo,
        isGguf: isGguf,
        onDownload: (variant) async {
          final api = context.read<AppState>().api;
          if (api == null) throw Exception('Not connected');
          await api.downloadModel(id, variant: variant);
          if (mounted) {
            toast(context, 'Download started on the server');
            await _refresh();
            if (mounted) Navigator.of(context).pop();
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final loadedCount = _models.where((m) => m.loaded).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Models'),
        actions: [
          if (loadedCount > 0)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(child: StatusPill(label: '$loadedCount loaded', color: StudioColors.success)),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Installed'), icon: Icon(Icons.memory_rounded, size: 16)),
                      ButtonSegment(value: 1, label: Text('Discover'), icon: Icon(Icons.explore_rounded, size: 16)),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (v) => setState(() => _tab = v.first),
                  ),
                ),
              ],
            ),
          ),
          if (_downloads.isNotEmpty) _DownloadsStrip(downloads: _downloads, onCancel: _cancelDownload),
          Expanded(
            child: _tab == 0 ? _buildInstalled() : _buildDiscover(),
          ),
        ],
      ),
    );
  }

  List<ModelInfo> get _filteredInstalled {
    switch (_instFilter) {
      case 'loaded':
        return _models.where((m) => m.loaded).toList();
      case 'gguf':
        return _models.where((m) => m.isGguf).toList();
      case 'mlx':
        return _models.where((m) => m.isMlx).toList();
      case 'vision':
        return _models.where((m) => m.isVision).toList();
      default:
        return _models;
    }
  }

  Widget _buildInstalled() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _models.isEmpty && _providers.isEmpty) {
      return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: _refresh));
    }
    if (_models.isEmpty && _providers.isEmpty) {
      return EmptyState(
        icon: Icons.inventory_2_outlined,
        title: 'No models installed',
        message: 'Search Hugging Face on the Discover tab to download a model to your Studio server.',
        action: FilledButton(onPressed: () => setState(() => _tab = 1), child: const Text('Discover models')),
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Row(
            children: [
              const Expanded(child: SectionHeader('On this server')),
              OutlinedButton.icon(
                onPressed: _openScanFolders,
                icon: const Icon(Icons.manage_search_rounded, size: 16),
                label: const Text('Scan folders'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final f in [('all', 'All'), ('loaded', 'Loaded'), ('gguf', 'GGUF'), ('mlx', 'MLX'), ('vision', 'Vision')])
                ChoiceChip(
                  label: Text(f.$2, style: const TextStyle(fontSize: 11.5)),
                  selected: _instFilter == f.$1,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) => setState(() => _instFilter = f.$1),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_filteredInstalled.isNotEmpty) ...[
            for (final m in _filteredInstalled)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ModelCard(
                  model: m,
                  busy: _busyId == m.id,
                  onToggle: () => _toggleLoad(m),
                ),
              ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Text(
                _models.isNotEmpty ? 'No models match this filter.' : 'No models installed on this server.',
                style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.55)),
              ),
            ),
          if (_cached.isNotEmpty) ...[
            const SectionHeader('Cached on disk'),
            for (final c in _cached)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: StudioCard(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          (c['repo_id'] ?? c['id'] ?? c['name'] ?? 'Cached model').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatBytes(asNum(c['size_bytes']) ?? asNum(c['total_size_bytes']) ?? asNum(c['size'])),
                        style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                      ),
                      if (c['partial'] == true) ...[
                        const SizedBox(width: 8),
                        const StatusPill(label: 'Partial', color: StudioColors.warning),
                      ],
                    ],
                  ),
                ),
              ),
          ],
          const SectionHeader('External providers'),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(
              'Models served by an external provider run on that provider’s endpoint, not on this Studio server.',
              style: TextStyle(fontSize: 11.5, color: context.colors.onSurface.withValues(alpha: 0.5)),
            ),
          ),
          if (_providers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'No external providers saved.',
                style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.55)),
              ),
            )
          else
            for (final p in _providers)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ProviderCard(provider: p),
              ),
        ],
      ),
    );
  }

  Widget _buildDiscover() {
    final scheme = context.colors;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: const InputDecoration(
                  hintText: 'Search Hugging Face…',
                  prefixIcon: Icon(Icons.search_rounded, size: 20),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 46,
              child: FilledButton(
                onPressed: _searching ? null : _search,
                child: _searching
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Search'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Downloads run on your Studio server. Pick a GGUF repo for quant choices.',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
        ),
        if (_searching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_searched && _results.isEmpty)
          const EmptyState(icon: Icons.search_off_rounded, title: 'No models found', message: 'Try a different search, like “Qwen3.5 GGUF”.')
        else if (_results.isNotEmpty) ...[
          const SectionHeader('Hugging Face results'),
          for (final r in _results)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: StudioCard(
                onTap: () => _openRepo(r),
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.11),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.cloud_download_outlined, size: 18, color: scheme.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (r['id'] ?? '').toString(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              '↓ ${Fmt.compact(asNum(r['downloads']) ?? 0)}',
                              '♥ ${(asNum(r['likes']) ?? 0).toString()}',
                              if (r['pipeline_tag'] != null) r['pipeline_tag'].toString(),
                            ].join('   ·   '),
                            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: scheme.onSurface.withValues(alpha: 0.35)),
                  ],
                ),
              ),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 46),
            child: Column(
              children: [
                Icon(Icons.travel_explore_rounded, size: 34, color: scheme.onSurface.withValues(alpha: 0.28)),
                const SizedBox(height: 10),
                Text(
                  'Find a model to download',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.75)),
                ),
                const SizedBox(height: 4),
                Text(
                  'Try “unsloth” or “Qwen3.5 GGUF”.',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.5)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ModelCard extends StatelessWidget {
  final ModelInfo model;
  final bool busy;
  final VoidCallback onToggle;

  const _ModelCard({required this.model, required this.busy, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final tags = [
      model.isGguf ? 'GGUF' : model.isMlx ? 'MLX' : model.isLora ? 'LoRA' : 'Model',
      if (model.quant.isNotEmpty) model.quant,
      if (model.isVision) 'Vision',
      if (model.isAudio) 'Audio',
      if (model.isEmbedding) 'Embedding',
      if (model.contextLength != null && model.contextLength! > 0) '${(model.contextLength! / 1000).round()}k ctx',
    ];
    return StudioCard(
      borderColor: model.loaded ? StudioColors.success.withValues(alpha: 0.4) : null,
      color: model.loaded ? StudioColors.success.withValues(alpha: 0.05) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.title,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.25),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      model.id,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.6)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (model.loaded) const StatusPill(label: 'Loaded', color: StudioColors.success),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final t in tags)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          t,
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.7)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 34,
                width: 104,
                child: model.loaded
                    ? OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: StudioColors.success,
                        ),
                        onPressed: busy ? null : onToggle,
                        icon: const Icon(Icons.power_settings_new_rounded, size: 15),
                        label: const Text('Unload', style: TextStyle(fontSize: 12)),
                      )
                    : FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: busy ? null : onToggle,
                        icon: busy
                            ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.play_arrow_rounded, size: 16),
                        label: Text(busy ? 'Loading…' : 'Load', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Read-only card for a saved external provider (OpenRouter, OpenAI, a
/// Custom / LM Studio endpoint, …). Its models run on the provider's
/// endpoint, so there is no Load button — just the model ids it serves.
class _ProviderCard extends StatelessWidget {
  final StudioProvider provider;

  const _ProviderCard({required this.provider});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = provider.displayName.isNotEmpty ? provider.displayName : provider.providerType;
    final meta = <String>[
      if (provider.providerType.isNotEmpty) provider.providerType,
      if (provider.apiType.isNotEmpty) provider.apiType,
      if (provider.authStatus.isNotEmpty) 'auth: ${provider.authStatus}',
      provider.hasApiKey ? 'API key saved' : 'No API key',
    ];
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.25),
                    ),
                    if (provider.baseUrl.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        provider.baseUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.6)),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              StatusPill(
                label: provider.isEnabled ? 'Enabled' : 'Disabled',
                color: provider.isEnabled ? StudioColors.success : StudioColors.warning,
              ),
            ],
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              meta.join('   ·   '),
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
            ),
          ],
          const SizedBox(height: 12),
          if (provider.models.isEmpty)
            Text(
              'No models reported by this provider.',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.55)),
            )
          else ...[
            Text(
              '${provider.models.length} model${provider.models.length == 1 ? '' : 's'} served',
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final model in provider.models)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      model,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DownloadsStrip extends StatelessWidget {
  final List<Map<String, dynamic>> downloads;
  final Future<void> Function(String repoId) onCancel;
  const _DownloadsStrip({required this.downloads, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Column(
        children: [
          for (final d in downloads)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.primary.withValues(alpha: 0.22)),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (d['repo_id'] ?? d['name'] ?? 'Download').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 5),
                          StudioBar(value: downloadProgress01(d), height: 5),
                          const SizedBox(height: 4),
                          Text(
                            [
                              downloadSummary(d),
                              if (downloadSpeedBps(d) != null) '${formatBytes(downloadSpeedBps(d))}/s',
                            ].join('   ·   '),
                            style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.cancel_rounded, size: 18),
                      tooltip: 'Cancel download',
                      onPressed: () => onCancel((d['repo_id'] ?? d['name'] ?? '').toString()),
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

class _RepoSheet extends StatefulWidget {
  final String repoId;
  final Map<String, dynamic> meta;
  final bool isGguf;
  final Future<void> Function(String? variant) onDownload;

  const _RepoSheet({
    required this.repoId,
    required this.meta,
    required this.isGguf,
    required this.onDownload,
  });

  @override
  State<_RepoSheet> createState() => _RepoSheetState();
}

class _RepoSheetState extends State<_RepoSheet> {
  List<Map<String, dynamic>> _variants = [];
  bool _loading = false;
  bool _busy = false;
  String? _selected;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isGguf) _loadVariants();
  }

  Future<void> _loadVariants() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = context.read<AppState>().api;
      if (api == null) throw Exception('Not connected');
      final j = await api.get('/api/hub/gguf-variants', query: {'repo_id': widget.repoId});
      final out = <Map<String, dynamic>>[];
      if (j is Map && j['variants'] is List) {
        for (final v in j['variants'] as List) {
          if (v is Map) out.add(Map<String, dynamic>.from(v));
        }
      }
      if (!mounted) return;
      setState(() {
        _variants = out;
        _loading = false;
        // Preselect the first not-yet-downloaded quant, else first.
        final pick = out.where((v) => v['downloaded'] != true).firstOrNull ?? out.firstOrNull;
        _selected = pick?['quant']?.toString() ?? pick?['filename']?.toString();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _go() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onDownload(widget.isGguf ? _selected : null);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final meta = widget.meta;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.repoId, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            [
              '↓ ${Fmt.compact(asNum(meta['downloads']) ?? 0)}',
              '♥ ${(asNum(meta['likes']) ?? 0).toString()}',
              if (meta['pipeline_tag'] != null) meta['pipeline_tag'].toString(),
            ].join('   ·   '),
            style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55)),
          ),
          const SizedBox(height: 14),
          if (_error != null) ErrorBox(_error!, onRetry: widget.isGguf ? _loadVariants : null),
          if (widget.isGguf) ...[
            const Text('Choose a quantization', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.42),
                child: ListView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, shrinkWrap: true,
                  children: [
                    for (final v in _variants)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          onTap: () => setState(() =>
                              _selected = v['quant']?.toString() ?? v['filename']?.toString()),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              color: _selected == (v['quant']?.toString() ?? v['filename']?.toString())
                                  ? scheme.primary.withValues(alpha: 0.1)
                                  : null,
                              border: Border.all(
                                color: _selected == (v['quant']?.toString() ?? v['filename']?.toString())
                                    ? scheme.primary.withValues(alpha: 0.55)
                                    : scheme.outlineVariant,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (v['quant'] ?? v['filename'] ?? '').toString(),
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        Fmt.bytes(asNum(v['download_size_bytes']) ?? asNum(v['size_bytes']) ?? 0),
                                        style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                                      ),
                                    ],
                                  ),
                                ),
                                if (v['downloaded'] == true)
                                  const StatusPill(label: 'Downloaded', color: StudioColors.success)
                                else if (v['partial'] == true)
                                  const StatusPill(label: 'Partial', color: StudioColors.warning),
                                if (_selected == (v['quant']?.toString() ?? v['filename']?.toString()))
                                  Padding(
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Icon(Icons.check_circle_rounded, size: 18, color: scheme.primary),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy || (widget.isGguf && _selected == null) ? null : _go,
              icon: _busy
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download_rounded, size: 18),
              label: Text(_busy ? 'Starting…' : 'Download to server'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'The model is downloaded to your Studio server, then appears in Installed.',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
        ],
      ),
    );
  }
}

/// Scan-folder manager: list configured folders, add a folder path, and
/// show the server's recommended folders. Only exposes what the
/// scan-folders endpoints support (list + add); no delete/scan trigger is
/// offered because the server does not define one for this build.
class _ScanFoldersSheet extends StatefulWidget {
  final StudioApi api;
  const _ScanFoldersSheet({required this.api});

  @override
  State<_ScanFoldersSheet> createState() => _ScanFoldersSheetState();
}

class _ScanFoldersSheetState extends State<_ScanFoldersSheet> {
  List<Map<String, dynamic>> _folders = [];
  List<Map<String, dynamic>> _recommended = [];
  bool _loading = true;
  bool _adding = false;
  String? _error;
  final _pathCtrl = TextEditingController();
  bool _recursive = false;

  @override
  void initState() {
    super.initState();
    _pathCtrl.addListener(() {
      if (mounted) setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final folders = await widget.api.fetchScanFolders();
      final recommended = await widget.api.fetchRecommendedFolders();
      if (!mounted) return;
      setState(() {
        _folders = folders;
        _recommended = recommended;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  Future<void> _add() async {
    final path = _pathCtrl.text.trim();
    if (path.isEmpty || _adding) return;
    setState(() => _adding = true);
    try {
      await widget.api.addScanFolder(path, recursive: _recursive);
      if (!mounted) return;
      _pathCtrl.clear();
      await _load();
      if (mounted) toast(context, 'Folder added');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Could not add folder: $e');
    } finally {
      if (mounted) setState(() => _adding = false);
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
          const Text('Scan folders', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            'Folders the server scans for local models (GGUF files on disk).',
            style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55)),
          ),
          const SizedBox(height: 14),
          if (_error != null) ErrorBox(_error!, onRetry: _load),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_folders.isEmpty)
            const EmptyState(
              icon: Icons.folder_open_rounded,
              title: 'No scan folders',
              message: 'Add a folder on the server that holds local model files.',
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.35),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final f in _folders)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: StudioCard(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (f['path'] ?? '').toString(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [
                                if (f['recursive'] == true) 'Recursive',
                                if (f['status'] != null) f['status'].toString(),
                                if (f['id'] != null) 'id ${f['id']}',
                              ].join('   ·   '),
                              style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (_recommended.isNotEmpty) ...[
            const SizedBox(height: 6),
            const Text('Recommended', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final r in _recommended)
                  ActionChip(
                    label: Text((r['path'] ?? r['name'] ?? r['id'] ?? '').toString()),
                    onPressed: () => setState(() => _pathCtrl.text = (r['path'] ?? '').toString()),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _pathCtrl,
            decoration: const InputDecoration(
              labelText: 'Folder path on the server',
              hintText: '/path/to/models',
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Scan recursively', style: TextStyle(fontSize: 13)),
            value: _recursive,
            onChanged: (v) => setState(() => _recursive = v),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _adding || _pathCtrl.text.trim().isEmpty ? null : _add,
              icon: _adding
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add folder'),
            ),
          ),
        ],
      ),
    );
  }
}
