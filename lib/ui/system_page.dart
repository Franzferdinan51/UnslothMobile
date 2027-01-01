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
  Map<String, dynamic> _usage = {};
  Map<String, dynamic> _profile = {};
  Map<String, dynamic> _disk = {};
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
      // Usage / profile / disk are best-effort extras: a 404 or parse
      // failure on this server build must not hide the host card.
      Map<String, dynamic> usage = {};
      Map<String, dynamic> profile = {};
      Map<String, dynamic> disk = {};
      try {
        final u = await api.get('/api/usage');
        if (u is Map) usage = Map<String, dynamic>.from(u);
      } catch (_) {}
      try {
        final p = await api.get('/api/profile/stats');
        if (p is Map) profile = Map<String, dynamic>.from(p);
      } catch (_) {}
      try {
        final d = await api.get('/api/system/disk');
        if (d is Map) disk = Map<String, dynamic>.from(d);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _live = live;
        _usage = usage;
        _profile = profile;
        _disk = disk;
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

  num? _numOf(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is num) return v;
      if (v is String) {
        final parsed = num.tryParse(v.trim());
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  Map<String, dynamic> _sub(Map<String, dynamic> m, String key) {
    final v = m[key];
    return v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
  }

  List<Map<String, dynamic>> _listOf(Map<String, dynamic> m, String key) {
    final v = m[key];
    if (v is List) return [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)];
    return const [];
  }

  /// Convert a disk value that may be bytes or already GB into GB.
  double? _gb(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = _numOf(m, [k]);
      if (v == null) continue;
      if (k.contains('bytes')) return v / 1073741824;
      return v.toDouble();
    }
    return null;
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
          if (_disk.isNotEmpty) _diskCard(),
          if (_usage.isNotEmpty) ..._usageSection(),
          if (_profile.isNotEmpty) ..._profileSection(),
        ],
      ),
    );
  }

  Widget _diskCard() {
    final totalGb = _gb(_disk, ['total_gb', 'total', 'total_bytes', 'totalBytes']);
    final freeGb = _gb(_disk, ['free_gb', 'free', 'free_bytes', 'freeBytes', 'available_gb', 'available']);
    final usedPct = _numOf(_disk, ['percent_used', 'used_percent', 'percent', 'usage_percent']);
    if (totalGb == null && freeGb == null && usedPct == null) return const SizedBox.shrink();
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Server storage', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (usedPct != null)
            StudioBar(
              value: (usedPct / 100).clamp(0.0, 1.0).toDouble(),
              height: 9,
              color: usedPct > 92 ? StudioColors.danger : usedPct > 80 ? StudioColors.warning : null,
            ),
          const SizedBox(height: 6),
          Text(
            [
              if (freeGb != null) '${Fmt.gb(freeGb)} free',
              if (totalGb != null) '${Fmt.gb(totalGb)} total',
              if (usedPct != null) '${Fmt.pct(usedPct)} used',
            ].join('   ·   '),
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }

  List<Widget> _usageSection() {
    final totals = _sub(_usage, 'totals');
    final series = _listOf(_usage, 'series');
    final models = _listOf(_usage, 'models');
    final providers = _listOf(_usage, 'providers');
    final widgets = <Widget>[];
    widgets.add(const SectionHeader('Usage'));
    final requests = _numOf(totals, ['requests', 'request_count', 'total_requests']) ?? _numOf(_usage, ['requests']);
    final totalTokens = _numOf(totals, ['totalTokens', 'total_tokens', 'tokens']) ?? _numOf(_usage, ['totalTokens', 'total_tokens']);
    final inputTokens = _numOf(totals, ['inputTokens', 'input_tokens']);
    final outputTokens = _numOf(totals, ['outputTokens', 'output_tokens']);
    widgets.add(
      Row(
        children: [
          Expanded(
            child: StatTile(
              label: 'Requests',
              value: Fmt.compact(requests ?? 0),
              caption: 'All time',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: StatTile(
              label: 'Tokens',
              value: Fmt.compact(totalTokens ?? 0),
              caption: inputTokens != null && outputTokens != null
                  ? '${Fmt.compact(inputTokens)} in · ${Fmt.compact(outputTokens)} out'
                  : 'All time',
            ),
          ),
        ],
      ),
    );
    if (series.length >= 2) {
      widgets.add(const SizedBox(height: 10));
      widgets.add(
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Tokens over time', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SparkChart(
                values: [
                  for (final p in series)
                    (_numOf(p, ['totalTokens', 'total_tokens', 'tokens', 'value']) ?? 0).toDouble(),
                ],
                height: 56,
              ),
            ],
          ),
        ),
      );
    }
    if (models.isNotEmpty || providers.isNotEmpty) {
      widgets.add(const SizedBox(height: 10));
      widgets.add(
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (models.isNotEmpty) ...[
                const Text('Top models', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                for (final m in models.take(5))
                  KVRow(
                    (m['model'] ?? m['name'] ?? m['id'] ?? 'Model').toString(),
                    Fmt.compact(_numOf(m, ['totalTokens', 'total_tokens', 'tokens', 'requests']) ?? 0),
                  ),
              ],
              if (providers.isNotEmpty) ...[
                if (models.isNotEmpty) const SizedBox(height: 6),
                const Text('Providers', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                for (final p in providers.take(5))
                  KVRow(
                    (p['provider'] ?? p['name'] ?? p['id'] ?? 'Provider').toString(),
                    Fmt.compact(_numOf(p, ['totalTokens', 'total_tokens', 'tokens', 'requests']) ?? 0),
                  ),
              ],
            ],
          ),
        ),
      );
    }
    return widgets;
  }

  List<Widget> _profileSection() {
    final totals = _sub(_profile, 'totals');
    final training = _sub(_profile, 'training');
    final speed = _sub(_profile, 'speed');
    final runs = _listOf(_profile, 'recentTrainingRuns');
    final widgets = <Widget>[];
    widgets.add(const SectionHeader('Activity'));
    widgets.add(
      Row(
        children: [
          Expanded(
            child: StatTile(
              label: 'Threads',
              value: Fmt.compact(_numOf(totals, ['threads', 'thread_count']) ?? 0),
              caption: '${Fmt.compact(_numOf(totals, ['messages', 'message_count']) ?? 0)} messages',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: StatTile(
              label: 'Active days',
              value: Fmt.compact(_numOf(_profile, ['activeDays', 'active_days']) ?? 0),
              caption: _numOf(_profile, ['streak']) != null ? '${_numOf(_profile, ['streak'])!.toInt()} day streak' : 'All time',
            ),
          ),
        ],
      ),
    );
    final extra = <String>[];
    final avgSpeed = _numOf(speed, ['avgTokPerSec', 'avg_tok_per_sec', 'avg_tps', 'average']);
    if (avgSpeed != null) extra.add('Avg ${avgSpeed.toStringAsFixed(1)} tok/s');
    final peakDay = _profile['peakDay'];
    if (peakDay is Map && peakDay.isNotEmpty) {
      extra.add('Peak: ${_strOf(Map<String, dynamic>.from(peakDay), ['date', 'day'])}');
    }
    final longest = _profile['longestChat'];
    if (longest is Map) {
      extra.add('Longest chat: ${_numOf(Map<String, dynamic>.from(longest), ['message_count', 'messages', 'count'])?.toString() ?? '—'} msgs');
    }
    if (extra.isNotEmpty) {
      widgets.add(const SizedBox(height: 10));
      widgets.add(
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in extra) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(e, style: const TextStyle(fontSize: 12.5))),
            ],
          ),
        ),
      );
    }
    if (training.isNotEmpty || runs.isNotEmpty) {
      widgets.add(const SectionHeader('Training'));
      if (training.isNotEmpty) {
        widgets.add(
          Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'Runs',
                  value: Fmt.compact(_numOf(training, ['runs', 'total_runs', 'count']) ?? 0),
                  caption: '${Fmt.compact(_numOf(training, ['completed', 'completed_runs']) ?? 0)} completed',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: StatTile(
                  label: 'Best loss',
                  value: _numOf(training, ['bestLoss', 'best_loss'])?.toStringAsFixed(3) ?? '—',
                  caption: '${Fmt.compact(_numOf(training, ['steps', 'total_steps']) ?? 0)} steps',
                ),
              ),
            ],
          ),
        );
      }
      if (runs.isNotEmpty) {
        widgets.add(const SizedBox(height: 10));
        widgets.add(
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Recent training runs', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                for (final r in runs.take(5))
                  KVRow(
                    (r['name'] ?? r['project'] ?? r['id'] ?? 'Run').toString(),
                    _numOf(r, ['finalLoss', 'final_loss', 'loss'])?.toStringAsFixed(3) ?? _strOf(r, ['status', 'state']),
                  ),
              ],
            ),
          ),
        );
      }
    }
    return widgets;
  }

  String _strOf(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v != null && v.toString().isNotEmpty) return v.toString();
    }
    return '';
  }
}
