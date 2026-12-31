import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class SystemPage extends StatefulWidget {
  const SystemPage({super.key});

  @override
  State<SystemPage> createState() => _SystemPageState();
}

class _SystemPageState extends State<SystemPage> with AutomaticKeepAliveClientMixin {
  SystemSnapshot? _snap;
  Map<String, dynamic> _live = {};
  bool _loading = true;
  String? _error;
  Timer? _poll;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load(initial: true);
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool initial = false}) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      final snap = await api.system();
      Map<String, dynamic> live = {};
      try {
        final l = await api.get('/api/system/live');
        if (l is Map) live = Map<String, dynamic>.from(l);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _live = live;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (initial) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  String _uptime(double seconds) {
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (d > 0) return '${d}d ${h}h';
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Host monitor'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded, size: 21),
            onPressed: () => _load(initial: true),
          ),
        ],
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final scheme = context.colors;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!, onRetry: () => _load(initial: true)));
    final s = _snap!;
    final cpu = (_live['cpu'] is Map) ? Map<String, dynamic>.from(_live['cpu']) : <String, dynamic>{};
    final software = (_live['software'] is Map) ? Map<String, dynamic>.from(_live['software']) : <String, dynamic>{};
    final temp = cpu['temperature_c'];
    final app = context.watch<AppState>();

    return RefreshIndicator(
      onRefresh: () => _load(initial: true),
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          StudioCard(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.dns_rounded, color: scheme.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(app.active?.name ?? 'Unsloth Studio', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (app.serverVersion.isNotEmpty) 'v${app.serverVersion}',
                          s.backend.isNotEmpty ? '${s.backend.toUpperCase()} backend' : '',
                          'up ${_uptime(s.uptimeSeconds)}',
                        ].where((e) => e.isNotEmpty).join(' · '),
                        style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55)),
                      ),
                    ],
                  ),
                ),
                StatusPill(label: 'Online', color: StudioColors.success),
              ],
            ),
          ),
          const SectionHeader('GPU'),
          if (s.gpuAvailable) ...[
            Row(
              children: [
                Expanded(
                  child: StatTile(
                    label: 'Utilization',
                    value: Fmt.pct(s.gpuUtilPct),
                    caption: s.gpuName,
                    progress: s.gpuUtilPct / 100,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StatTile(
                    label: 'Temperature',
                    value: '${s.gpuTempC.toStringAsFixed(0)}°C',
                    caption: s.powerDrawW != null ? '${s.powerDrawW!.toStringAsFixed(0)} W draw' : 'GPU temp',
                    color: s.gpuTempC > 80 ? StudioColors.danger : StudioColors.success,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            StudioCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('Unified memory', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      Text(
                        '${Fmt.gb(s.vramUsedGb)} / ${Fmt.gb(s.vramTotalGb)}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  StudioBar(
                    value: s.vramTotalGb > 0 ? s.vramUsedGb / s.vramTotalGb : 0,
                    height: 9,
                  ),
                ],
              ),
            ),
          ] else
            StudioCard(
              child: Row(
                children: [
                  Icon(Icons.memory_rounded, size: 18, color: scheme.onSurface.withValues(alpha: 0.5)),
                  const SizedBox(width: 10),
                  Expanded(child: Text('No GPU detected — CPU backend (${s.backend}).', style: const TextStyle(fontSize: 13))),
                ],
              ),
            ),
          const SectionHeader('System'),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'CPU',
                  value: Fmt.pct(s.cpuUsage),
                  caption: temp != null ? '${s.cpuCount} cores · ${(temp as num).toStringAsFixed(0)}°C' : '${s.cpuCount} cores',
                  progress: s.cpuUsage / 100,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: StatTile(
                  label: 'Memory',
                  value: Fmt.pct(s.memPercentUsed),
                  caption: '${Fmt.gb(s.memAvailableGb)} free of ${Fmt.gb(s.memTotalGb)}',
                  progress: s.memPercentUsed / 100,
                  color: s.memPercentUsed > 88 ? StudioColors.danger : scheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('Disk', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text(
                      '${Fmt.gb(s.diskFreeGb)} free of ${Fmt.gb(s.diskTotalGb)}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                StudioBar(
                  value: s.diskPercentUsed / 100,
                  height: 9,
                  color: s.diskPercentUsed > 92 ? StudioColors.danger : s.diskPercentUsed > 80 ? StudioColors.warning : null,
                ),
                const SizedBox(height: 4),
                Text(
                  '${Fmt.pct(s.diskPercentUsed)} used',
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
                ),
              ],
            ),
          ),
          const SectionHeader('Host'),
          StudioCard(
            child: Column(
              children: [
                KVRow('Platform', s.platform),
                KVRow('Backend', s.backend.isEmpty ? '—' : s.backend),
                KVRow('Python', s.pythonVersion),
                KVRow('Studio', software['studio']?.toString() ?? app.serverVersion),
                KVRow('llama.cpp', software['llama_cpp']?.toString() ?? '—'),
                KVRow('CPU', cpu['name']?.toString() ?? '—'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
