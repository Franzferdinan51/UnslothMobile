import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Opens the model picker. Returns the selected [ModelInfo] (loaded or to load).
Future<ModelInfo?> showModelPicker(BuildContext context, {String? currentId, bool loadOnPick = true}) {
  return showStudioSheet<ModelInfo>(
    context: context,
    builder: (_) => ModelPickerSheet(currentId: currentId, loadOnPick: loadOnPick),
  );
}

class ModelPickerSheet extends StatefulWidget {
  final String? currentId;
  final bool loadOnPick;
  const ModelPickerSheet({super.key, this.currentId, this.loadOnPick = true});

  @override
  State<ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<ModelPickerSheet> {
  List<ModelInfo> _models = [];
  bool _loading = true;
  String? _error;
  String _filter = '';
  String? _busyId;
  String? _loadError;
  Timer? _poll;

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
      if (!mounted) return;
      setState(() {
        _models = m;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _pick(ModelInfo m) async {
    if (m.loaded || !widget.loadOnPick) {
      Navigator.of(context).pop(m);
      return;
    }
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
      _poll = Timer.periodic(const Duration(seconds: 2), (_) async {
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
        if (!mounted) return;
        try {
          final list = await api.models();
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
            if (mounted) Navigator.of(context).pop(fresh ?? m);
          }
        } catch (_) {}
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busyId = null;
        _loadError = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final shown = _models.where((m) {
      if (_filter.trim().isEmpty) return true;
      final q = _filter.toLowerCase();
      return m.name.toLowerCase().contains(q) || m.id.toLowerCase().contains(q);
    }).toList();
    final loaded = _models.where((m) => m.loaded).toList();

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (v) => setState(() => _filter = v),
              decoration: const InputDecoration(
                hintText: 'Search installed models',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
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
                    : shown.isEmpty
                        ? EmptyState(
                            icon: Icons.model_training_rounded,
                            title: 'No installed models',
                            message: 'Download one from the Models tab, then pick it here.',
                            action: FilledButton(
                              onPressed: () {
                                Navigator.of(context).pop();
                              },
                              child: const Text('Close'),
                            ),
                          )
                        : RefreshIndicator(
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
                                    color: isCurrent
                                        ? scheme.primary.withValues(alpha: 0.08)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(14),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: isBusy ? null : () => _pick(m),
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
                                              Icon(Icons.download_done_rounded,
                                                  size: 18, color: scheme.onSurface.withValues(alpha: 0.35)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
          ),
        ],
      ),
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
