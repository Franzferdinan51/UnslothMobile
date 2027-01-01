import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/api_ext_create.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Compact wrapping tool selector that shows EVERY tool label in full — never
/// clips the 4th chip like a single-line horizontal chip strip.
Widget buildToolChipWrap<T>({
  required List<T> items,
  required String selectedId,
  required String Function(T) idOf,
  required String Function(T) labelOf,
  required IconData Function(T) iconOf,
  required ValueChanged<String> onSelected,
}) {
  return Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final item in items)
        _ToolPill(
          label: labelOf(item),
          icon: iconOf(item),
          selected: idOf(item) == selectedId,
          onTap: () => onSelected(idOf(item)),
        ),
    ],
  );
}

class _ToolPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ToolPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final fg = selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.78);
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.14) : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? scheme.primary.withValues(alpha: 0.45) : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Slim single-card model status strip replacing bulky family-chip cards.
class CompactModelStatusBar extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool loaded;
  final String repo;
  final String family;
  final List<String> families;
  final VoidCallback onRefresh;
  final String loadEndpoint; // /api/inference/images/load or /video/load

  const CompactModelStatusBar({
    super.key,
    required this.title,
    required this.icon,
    required this.loaded,
    required this.repo,
    required this.family,
    required this.families,
    required this.onRefresh,
    required this.loadEndpoint,
  });

  String get _shortRepo {
    final r = repo.trim();
    if (r.isEmpty) return '';
    return r.split('/').last;
  }

  Future<void> _openLoadDialog(BuildContext context) async {
    await showStudioSheet<void>(
      context: context,
      builder: (ctx) => _ModelLoadSheet(title: title, endpoint: loadEndpoint, onDone: onRefresh),
    );
  }

  void _openSupported(BuildContext context) {
    showStudioSheet<void>(
      context: context,
      scroll: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Supported $title families', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              'Studio on this server can load these model families. Use Load to start a model by its Hugging Face repo or local path.',
              style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.65)),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final f in families) Chip(label: Text(f), visualDensity: VisualDensity.compact)],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: loaded ? StudioColors.success.withValues(alpha: 0.3) : scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: loaded ? StudioColors.success : scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        loaded ? (_shortRepo.isNotEmpty ? _shortRepo : '$title loaded') : title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 6),
                    StatusPill(
                      label: loaded ? 'Loaded' : 'Not loaded',
                      color: loaded ? StudioColors.success : StudioColors.warning,
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  loaded ? (family.isNotEmpty ? 'Family: $family' : 'Ready to create') : 'Load a model here or on Studio to enable Generate',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.58)),
                ),
              ],
            ),
          ),
          FilledButton.tonal(
            onPressed: () => _openLoadDialog(context),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(loaded ? 'Change' : 'Load', style: const TextStyle(fontSize: 12.5)),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 19),
            tooltip: 'Refresh status',
            visualDensity: VisualDensity.compact,
            onPressed: onRefresh,
          ),
          if (families.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.info_outline_rounded, size: 19),
              tooltip: 'Supported families',
              visualDensity: VisualDensity.compact,
              onPressed: () => _openSupported(context),
            ),
        ],
      ),
    );
  }
}

class _ModelLoadSheet extends StatefulWidget {
  final String title;
  final String endpoint;
  final VoidCallback onDone;

  const _ModelLoadSheet({required this.title, required this.endpoint, required this.onDone});

  @override
  State<_ModelLoadSheet> createState() => _ModelLoadSheetState();
}

class _ModelLoadSheetState extends State<_ModelLoadSheet> {
  late final TextEditingController _repo;
  String _kind = 'auto';
  final TextEditingController _gguf = TextEditingController();
  bool _localOnly = false;
  bool _loading = false;
  String? _error;

  List<String> get _suggestions => widget.endpoint.contains('video')
      ? const ['Wan-AI/Wan2.2-TI2V-5B', 'unsloth/Wan2.2-TI2V-5B-GGUF', 'Lightricks/LTX-Video']
      : const ['black-forest-labs/FLUX.1-schnell', 'Tongyi-MAI/Z-Image-Turbo', 'stabilityai/sd-xl-base-1.0', 'Qwen/Qwen-Image'];

  @override
  void initState() {
    super.initState();
    _repo = TextEditingController(text: _suggestions.first);
  }

  @override
  void dispose() {
    _repo.dispose();
    _gguf.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    final repo = _repo.text.trim();
    if (api == null || repo.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final body = <String, dynamic>{
        'model_path': repo,
        'local_files_only': _localOnly,
      };
      if (_kind != 'auto') body['model_kind'] = _kind;
      if (_kind == 'gguf' && _gguf.text.trim().isNotEmpty) body['gguf_filename'] = _gguf.text.trim();
      await api.post(widget.endpoint, body, const Duration(seconds: 180));
      if (!mounted) return;
      toast(context, 'Model loaded on Studio — tap refresh to confirm.');
      Navigator.of(context).pop();
      widget.onDone();
    } on StudioApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Load ${widget.title}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            'Runs on your Studio Mac only when you tap Load. Loading can download files and use server memory.',
            style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.65)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _repo,
            decoration: const InputDecoration(labelText: 'Hugging Face repo id or local path', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in _suggestions)
                ActionChip(
                  label: Text(s.split('/').last, style: const TextStyle(fontSize: 11.5)),
                  onPressed: () => setState(() => _repo.text = s),
                ),
            ],
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Model kind', border: OutlineInputBorder(), isDense: true),
            items: const [
              DropdownMenuItem(value: 'auto', child: Text('Auto detect')),
              DropdownMenuItem(value: 'pipeline', child: Text('Diffusers pipeline')),
              DropdownMenuItem(value: 'gguf', child: Text('GGUF checkpoint')),
              DropdownMenuItem(value: 'single_file', child: Text('Single-file checkpoint')),
            ],
            onChanged: (v) => setState(() => _kind = v ?? 'auto'),
          ),
          if (_kind == 'gguf') ...[
            const SizedBox(height: 10),
            TextField(
              controller: _gguf,
              decoration: const InputDecoration(labelText: 'GGUF filename (inside repo)', border: OutlineInputBorder()),
            ),
          ],
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _localOnly,
            onChanged: (v) => setState(() => _localOnly = v ?? false),
            title: const Text('Local / cached files only', style: TextStyle(fontSize: 13)),
            subtitle: const Text('Fail instead of downloading missing files', style: TextStyle(fontSize: 11.5)),
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(_error!, style: const TextStyle(color: StudioColors.danger, fontSize: 12.5)),
          ],
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _loading || _repo.text.trim().isEmpty ? null : _load,
            icon: _loading
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.download_for_offline_outlined, size: 19),
            label: Text(_loading ? 'Loading on Studio…' : 'Load model'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          ),
        ],
      ),
    );
  }
}

/// Proportional box + label aspect presets for image dimensions.
List<(String, int, int)> imageAspectChoicesForBase(int base) {
  final b = ((base / 64).round() * 64).clamp(512, 1536).toInt();
  int snap16(num v) => ((v / 16).round() * 16).clamp(256, 2048).toInt();
  return [
    ('1:1', b, b),
    ('16:9', b, snap16(b * 9 / 16)),
    ('9:16', snap16(b * 9 / 16), b),
    ('4:3', b, snap16(b * 3 / 4)),
    ('3:4', snap16(b * 3 / 4), b),
    ('3:2', b, snap16(b * 2 / 3)),
  ];
}

class VisualAspectSelector extends StatelessWidget {
  final List<(String, int, int)> choices;
  final int width;
  final int height;
  final ValueChanged<(int, int)> onSelected;

  const VisualAspectSelector({
    super.key,
    required this.choices,
    required this.width,
    required this.height,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final hasMatch = choices.any((c) => c.$2 == width && c.$3 == height);
    final cells = [
      ...choices,
      if (!hasMatch) (_aspectLabel(width, height), width, height),
    ];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final c in cells)
          _AspectCell(
            label: c.$1,
            w: c.$2,
            h: c.$3,
            selected: width == c.$2 && height == c.$3,
            color: scheme.primary,
            onTap: () => onSelected((c.$2, c.$3)),
          ),
      ],
    );
  }
}

String _aspectLabel(int w, int h) {
  if (w <= 0 || h <= 0) return '$w×$h';
  final r = w / h;
  if ((r - 1).abs() < 0.02) return '1:1';
  if ((r - 16 / 9).abs() < 0.04) return '16:9';
  if ((r - 9 / 16).abs() < 0.04) return '9:16';
  if ((r - 4 / 3).abs() < 0.04) return '4:3';
  if ((r - 3 / 4).abs() < 0.04) return '3:4';
  if ((r - 3 / 2).abs() < 0.04) return '3:2';
  return '$w×$h';
}

class _AspectCell extends StatelessWidget {
  final String label;
  final int w;
  final int h;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  const _AspectCell({
    required this.label,
    required this.w,
    required this.h,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = w > 0 && h > 0 ? w / h : 1.0;
    double bw = 20;
    double bh = 20;
    if (ratio >= 1) {
      bw = (20 * ratio).clamp(14.0, 28.0);
    } else {
      bh = (20 / ratio).clamp(14.0, 28.0);
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.13) : context.colors.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? color.withValues(alpha: 0.6) : Colors.transparent),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 28,
              width: 30,
              child: Center(
                child: Container(
                  width: bw,
                  height: bh,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: selected ? color : context.colors.onSurface.withValues(alpha: 0.45), width: 1.6),
                  ),
                ),
              ),
            ),
            Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: selected ? color : null)),
            Text('$w×$h', style: TextStyle(fontSize: 9.5, color: context.colors.onSurface.withValues(alpha: 0.55))),
          ],
        ),
      ),
    );
  }
}

/// Reusable server-backed preset bar for image or video generation.
class GenerationPresetBar extends StatefulWidget {
  final String kind; // 'image' | 'video'
  final Map<String, dynamic> Function() buildCurrentParams;
  final void Function(Map<String, dynamic> params, String presetName) onApply;
  final bool applyInitialParams;

  const GenerationPresetBar({
    super.key,
    required this.kind,
    required this.buildCurrentParams,
    required this.onApply,
    this.applyInitialParams = true,
  });

  @override
  State<GenerationPresetBar> createState() => GenerationPresetBarState();
}

class GenerationPresetBarState extends State<GenerationPresetBar> {
  GenerationPresetBundle? _bundle;
  bool _loading = false;
  bool _appliedInitial = false;
  String? _selectedName;
  String? _error;
  StudioApi? _api;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = context.read<AppState>().api;
    if (_api != api) {
      _api = api;
      _load();
    }
  }

  Future<void> reload({bool reapply = false}) => _load(reapply: reapply);

  Future<void> _load({bool reapply = false}) async {
    final api = _api ?? context.read<AppState>().api;
    if (api == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final b = await api.getGenerationPresets(widget.kind);
      if (!mounted) return;
      setState(() {
        _bundle = b;
        _loading = false;
        _selectedName = b.activePreset.isEmpty ? 'Default' : b.activePreset;
        final names = b.names;
        if (!names.contains(_selectedName)) _selectedName = 'Default';
      });
      if (!_appliedInitial || reapply) {
        _appliedInitial = true;
        final params = b.currentParams;
        if (widget.applyInitialParams && params.isNotEmpty) {
          widget.onApply(params, _selectedName ?? b.activePreset);
        }
      }
    } on StudioApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _select(String name) async {
    final api = context.read<AppState>().api;
    final b = _bundle;
    if (b == null) return;
    setState(() => _selectedName = name);
    Map<String, dynamic> params = widget.kind == 'image'
        ? {'negativePrompt': '', 'width': 1024, 'height': 1024, 'steps': 9, 'guidance': 0.0, 'batchSize': 1, 'runs': 1}
        : {'negativePrompt': '', 'width': 768, 'height': 512, 'durationSeconds': 3, 'steps': 8, 'guidance': 1.0};
    final custom = b.paramsFor(name);
    if (name != 'Default' && custom != null) {
      params = custom;
    } else if (name == 'Default' && b.activePreset == 'Default') {
      params = b.currentParams;
    }
    widget.onApply(params, name);
    if (api != null) {
      try {
        final updated = await api.selectGenerationPreset(widget.kind, name, params);
        if (mounted) setState(() => _bundle = updated);
      } on StudioApiException catch (e) {
        if (mounted) toast(context, 'Preset applied locally; server sync failed: ${e.message}');
      }
    }
  }

  Future<void> _savePresetDialog() async {
    final api = context.read<AppState>().api;
    if (api == null) {
      toast(context, 'Connect to Studio to save presets');
      return;
    }
    final ctrl = TextEditingController(text: _selectedName == 'Default' || _selectedName == null ? '' : _selectedName!);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save generation preset'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(hintText: 'Preset name (e.g. Portrait fast)', border: OutlineInputBorder()),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final params = widget.buildCurrentParams();
    try {
      await api.saveCustomGenerationPreset(widget.kind, name, params);
      await api.selectGenerationPreset(widget.kind, name, params);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      setState(() => _selectedName = name);
      toast(context, 'Preset “$name” saved');
    } on StudioApiException catch (e) {
      if (mounted) toast(context, 'Could not save preset: ${e.message}');
    }
  }

  Future<void> _openPresetPicker() async {
    final api = context.read<AppState>().api;
    var names = _bundle?.names ?? const ['Default'];
    await showStudioSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final cur = names.contains(_selectedName) ? _selectedName! : 'Default';
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 26),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Generation presets', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Save current'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _savePresetDialog();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final name in names)
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: Icon(
                            name == cur ? Icons.check_circle_rounded : Icons.circle_outlined,
                            size: 20,
                            color: name == cur ? context.colors.primary : context.colors.onSurface.withValues(alpha: 0.35),
                          ),
                          title: Text(name, style: TextStyle(fontWeight: name == cur ? FontWeight.w700 : FontWeight.w500)),
                          subtitle: name == 'Default' ? const Text('Studio default settings', style: TextStyle(fontSize: 11.5)) : null,
                          trailing: name == 'Default'
                              ? null
                              : IconButton(
                                  tooltip: 'Delete preset $name',
                                  icon: const Icon(Icons.delete_outline_rounded, size: 20, color: StudioColors.danger),
                                  onPressed: () async {
                                    if (api != null) {
                                      try {
                                        await api.deleteCustomGenerationPreset(widget.kind, name);
                                      } on StudioApiException catch (e) {
                                        if (mounted) toast(context, e.message);
                                        return;
                                      }
                                    }
                                    await _load();
                                    if (!mounted) return;
                                    if (_selectedName == name || !(_bundle?.names.contains(cur) ?? true)) {
                                      _selectedName = 'Default';
                                    }
                                    names = _bundle?.names ?? const ['Default'];
                                    setLocal(() {});
                                  },
                                ),
                          onTap: () {
                            Navigator.pop(ctx);
                            _select(name);
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = _bundle?.names ?? const ['Default'];
    final current = names.contains(_selectedName) ? _selectedName! : 'Default';
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Material(
                  color: context.colors.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: _openPresetPicker,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      child: Row(
                        children: [
                          Icon(Icons.tune_rounded, size: 16, color: context.colors.primary),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              'Preset: $current',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (_loading)
                            const Padding(
                              padding: EdgeInsets.only(right: 6),
                              child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                            ),
                          const Icon(Icons.expand_more_rounded, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Save current settings as preset',
                icon: const Icon(Icons.bookmark_add_outlined, size: 21),
                visualDensity: VisualDensity.compact,
                onPressed: _savePresetDialog,
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 2),
              child: Text('Presets offline: $_error',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: StudioColors.warning)),
            ),
        ],
      ),
    );
  }
}
