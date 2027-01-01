import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Result of a model pick: a local Studio model, or a model served by a saved
/// external provider (OpenRouter, OpenAI, a Custom / LM Studio endpoint, …).
class ModelChoice {
  final ModelInfo? local;
  final ExternalModel? external;
  const ModelChoice.local(this.local) : external = null;
  const ModelChoice.external(this.external) : local = null;

  String get id => external?.threadModelId ?? local?.id ?? '';
  String get label => external?.shortName ?? local?.shortName ?? 'Select a model';

  /// Resolves a thread's stored `modelId` (local id or `external::pid::model`).
  static ModelChoice? ofThread(String modelId, List<StudioProvider> providers) {
    if (modelId.isEmpty) return null;
    final ext = ExternalModel.tryParse(modelId);
    if (ext != null) {
      final p = providers.where((p) => p.id == ext.providerId).firstOrNull;
      return ModelChoice.external(p == null ? ext : ext.withProvider(p));
    }
    return null;
  }
}

/// Opens the model picker. Returns the chosen model, or null when dismissed.
///
/// Local models are loaded on pick (unless [loadOnPick] is false). Models served
/// by an external provider are selected directly — they are never loaded or
/// downloaded on this host.
Future<ModelChoice?> showModelPicker(
  BuildContext context, {
  String? currentId,
  bool loadOnPick = true,
  bool localOnly = false,
}) {
  return showStudioSheet<ModelChoice>(
    context: context,
    builder: (_) => ModelPickerSheet(currentId: currentId, loadOnPick: loadOnPick, localOnly: localOnly),
  );
}

class ModelPickerSheet extends StatefulWidget {
  final String? currentId;
  final bool loadOnPick;
  final bool localOnly;
  const ModelPickerSheet({super.key, this.currentId, this.loadOnPick = true, this.localOnly = false});

  @override
  State<ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<ModelPickerSheet> {
  List<ModelInfo> _models = [];
  List<StudioProvider> _providers = [];
  bool _loading = true;
  String? _error;
  String _filter = '';
  String? _busyId;
  String? _loadError;
  Timer? _poll;
  int _tab = 0; // 0 = local models, 1 = providers

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = context.read<AppState>().api;
      if (api == null) throw StudioApiException('Not connected');
      final m = await api.models();
      var provs = <StudioProvider>[];
      if (!widget.localOnly) {
        try {
          provs = await api.providers();
        } catch (_) {
          // Older servers may not expose /api/providers/ — local list still works.
        }
      }
      if (!mounted) return;
      setState(() {
        _models = m;
        _providers = provs;
        _loading = false;
        // If a provider currently has the selection, open on that tab.
        if (!widget.localOnly && provs.isNotEmpty && (widget.currentId ?? '').startsWith('external::')) {
          _tab = 1;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _pickLocal(ModelInfo m) async {
    if (m.loaded || !widget.loadOnPick) {
      Navigator.of(context).pop(ModelChoice.local(m));
      return;
    }
    _poll?.cancel();
    setState(() {
      _busyId = m.id;
      _loadError = null;
    });
    try {
      final api = context.read<AppState>().api!;
      await api.loadModel(m.id, variant: m.isGguf ? m.quant : null);
      // Poll the load until the model reports loaded on the server.
      _poll?.cancel();
      var attempts = 0;
      var tickInFlight = false;
      var popped = false;
      _poll = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (tickInFlight || popped || !mounted) return;
        if (++attempts > 240) {
          _poll?.cancel();
          if (mounted) {
            setState(() {
              _busyId = null;
              _loadError = 'Still loading after 8 minutes — check the System tab or the desktop Studio.';
            });
          }
          return;
        }
        tickInFlight = true;
        try {
          final list = await api.models();
          if (!mounted || popped) return;
          final fresh = list.where((x) => x.id == m.id).firstOrNull;
          final loaded = fresh?.loaded == true;
          setState(() {
            _models = list;
            if (!loaded) _busyId = m.id;
            if (loaded) {
              _busyId = null;
              _poll?.cancel();
            }
          });
          if (loaded) {
            popped = true;
            _poll?.cancel();
            if (mounted && Navigator.of(context).canPop()) {
              Navigator.of(context).pop(ModelChoice.local(fresh ?? m));
            }
          }
        } catch (_) {} finally {
          tickInFlight = false;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busyId = null;
        _loadError = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  void _pickExternal(StudioProvider p, String model) {
    Navigator.of(context).pop(ModelChoice.external(ExternalModel.fromProvider(p, model)));
  }

  String get _q => _filter.trim().toLowerCase();

  bool _modelMatches(ModelInfo m) =>
      _q.isEmpty || m.name.toLowerCase().contains(_q) || m.id.toLowerCase().contains(_q);

  bool _providerMatches(StudioProvider p) =>
      _q.isEmpty ||
      p.displayName.toLowerCase().contains(_q) ||
      p.providerType.toLowerCase().contains(_q) ||
      p.models.any((m) => m.toLowerCase().contains(_q));

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final loaded = _models.where((m) => m.loaded).toList();
    final providerModels = _providers.fold<int>(0, (n, p) => n + p.models.length);

    // Size the sheet off the height left after the keyboard so the header and
    // search never get pushed off a short (landscape) viewport.
    final mq = MediaQuery.of(context);
    final remaining = mq.size.height - mq.viewInsets.bottom;
    return SizedBox(
      height: (remaining * 0.78).clamp(220.0, 640.0),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: Row(
              children: [
                const Text('Choose a model', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const Spacer(),
                if (loaded.isNotEmpty)
                  StatusPill(label: '${loaded.length} loaded', color: StudioColors.success),
              ],
            ),
          ),
          if (!widget.localOnly)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  ButtonSegment<int>(
                    value: 0,
                    icon: const Icon(Icons.memory_rounded, size: 16),
                    label: Text('Local (${_models.length})', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    icon: const Icon(Icons.cloud_outlined, size: 16),
                    label: Text('Providers ($providerModels)', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() => _tab = s.first),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (v) => setState(() => _filter = v),
              decoration: InputDecoration(
                hintText: _tab == 0 || widget.localOnly ? 'Search installed models' : 'Search provider models',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (_loadError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              child: ErrorBox(_loadError!, onRetry: null),
            ),
          if (_busyId != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Loading model… this can take a minute on big weights',
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.75)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: ErrorBox(_error!, onRetry: _load))
                    : (_tab == 0 || widget.localOnly)
                        ? _localList(shown: _models.where(_modelMatches).toList())
                        : _providerList(),
          ),
        ],
      ),
    );
  }

  Widget _localList({required List<ModelInfo> shown}) {
    final scheme = context.colors;
    if (shown.isEmpty) {
      return EmptyState(
        icon: Icons.model_training_rounded,
        title: 'No installed models',
        message: 'Download one from the Models tab, then pick it here.',
        action: FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        itemCount: shown.length,
        itemBuilder: (ctx, i) {
          final m = shown[i];
          final isCurrent = m.id == widget.currentId;
          final isBusy = _busyId == m.id;
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: isCurrent ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: isBusy ? null : () => _pickLocal(m),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  child: Row(
                    children: [
                      _ModelGlyph(model: m, busy: isBusy),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              m.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                            ),
                            const SizedBox(height: 3),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                _MiniTag(m.isGguf ? 'GGUF' : m.isMlx ? 'MLX' : m.isLora ? 'LoRA' : 'Model'),
                                if (m.quant.isNotEmpty) _MiniTag(m.quant),
                                if (m.isVision) const _MiniTag('Vision'),
                                if (m.isAudio) const _MiniTag('Audio'),
                                if (m.isEmbedding) const _MiniTag('Embedding'),
                                if (m.contextLength != null && m.contextLength! > 0)
                                  _MiniTag('${(m.contextLength! / 1000).round()}k ctx'),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (isBusy)
                        const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      else if (m.loaded)
                        const StatusPill(label: 'Loaded', color: StudioColors.success)
                      else
                        Icon(Icons.memory_rounded, size: 18, color: scheme.onSurface.withValues(alpha: 0.35)),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _providerList() {
    final scheme = context.colors;
    final visible = _providers.where(_providerMatches).toList();
    if (visible.isEmpty) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: _providers.isEmpty ? 'No external providers' : 'No providers match',
        message: _providers.isEmpty
            ? 'Add a provider in Studio (Connections) — OpenRouter, OpenAI, or a Custom endpoint such as '
                'LM Studio — then its models show up here and can be chatted with directly.'
            : 'Nothing matches "$_filter".',
      );
    }
    final children = <Widget>[];
    for (final p in visible) {
      final models = p.models
          .where((m) => _q.isEmpty || m.toLowerCase().contains(_q) || p.displayName.toLowerCase().contains(_q))
          .toList();
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
        child: Row(
          children: [
            Icon(
              p.isCustom ? Icons.dns_rounded : Icons.cloud_rounded,
              size: 16,
              color: p.isEnabled ? scheme.primary : scheme.onSurface.withValues(alpha: 0.4),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                  color: scheme.onSurface.withValues(alpha: p.isEnabled ? 0.75 : 0.45),
                ),
              ),
            ),
            if (!p.isEnabled)
              StatusPill(label: 'Disabled in Studio', color: scheme.onSurface.withValues(alpha: 0.4))
            else if (p.hasApiKey && p.authStatus != 'connected')
              StatusPill(label: p.authStatus, color: StudioColors.warning)
            else
              _MiniTag(p.providerType),
          ],
        ),
      ));
      if (models.isEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(30, 4, 12, 10),
          child: Text(
            'No models configured for this provider.',
            style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
        ));
      }
      for (final model in models) {
        final ext = ExternalModel.fromProvider(p, model);
        final isCurrent = widget.currentId == ext.threadModelId;
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: isCurrent ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: p.isEnabled ? () => _pickExternal(p, model) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: (p.isEnabled ? scheme.primary : scheme.onSurface).withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        p.isCustom ? Icons.lan_rounded : Icons.cloud_queue_rounded,
                        size: 18,
                        color: p.isEnabled ? scheme.primary : scheme.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            model,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: scheme.onSurface.withValues(alpha: p.isEnabled ? 1 : 0.5),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            p.isCustom && p.baseUrl.isNotEmpty
                                ? 'No load needed · served at ${p.baseUrl.replaceFirst(RegExp(r'^https?://'), '')}'
                                : 'No load needed · chat goes straight to ${p.displayName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (isCurrent)
                      StatusPill(label: 'Selected', color: scheme.primary)
                    else
                      Icon(Icons.chevron_right_rounded, size: 18, color: scheme.onSurface.withValues(alpha: 0.35)),
                  ],
                ),
              ),
            ),
          ),
        ));
      }
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: children),
    );
  }
}

class _ModelGlyph extends StatelessWidget {
  final ModelInfo model;
  final bool busy;
  const _ModelGlyph({required this.model, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final color = model.loaded ? StudioColors.success : scheme.primary;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        model.isEmbedding
            ? Icons.hub_rounded
            : model.isAudio
                ? Icons.graphic_eq_rounded
                : model.isVision
                    ? Icons.visibility_rounded
                    : Icons.memory_rounded,
        size: 18,
        color: color,
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  final String text;
  const _MiniTag(this.text);

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.65)),
      ),
    );
  }
}

/// Shows a compact "what is loaded right now" strip used on the home tabs.
class LoadedModelStrip extends StatelessWidget {
  final List<ModelInfo> models;
  final VoidCallback? onTap;
  const LoadedModelStrip({super.key, required this.models, this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final loaded = models.where((m) => m.loaded).toList();
    if (loaded.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: StudioCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        color: StudioColors.success.withValues(alpha: 0.07),
        borderColor: StudioColors.success.withValues(alpha: 0.25),
        child: Row(
          children: [
            const Icon(Icons.check_circle_rounded, size: 17, color: StudioColors.success),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                '${loaded.map((m) => m.shortName).join(' · ')} loaded',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: scheme.onSurface.withValues(alpha: 0.4)),
          ],
        ),
      ),
    );
  }
}
