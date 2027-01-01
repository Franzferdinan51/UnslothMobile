import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Extra data-recipe calls on top of [StudioApi]'s public get/post methods.
/// Probed live against Unsloth Studio:
///   GET    /api/data-recipe/recipes            -> {"recipes": [...]}
///   GET    /api/data-recipe/recipes/{id}       -> recipe record (404 "Recipe not found" for a dummy id)
///   GET    /api/data-recipe/jobs/current       -> 404 {"detail": "no job"} when idle
///   POST   /api/data-recipe/jobs/{job_id}/cancel
///   POST   /api/data-recipe/jobs               -> requires a RecipePayload; no valid
///     payload was probed, so this page has no Start action (read-only).
extension RecipesApi on StudioApi {
  Future<List<Map<String, dynamic>>> fetchRecipes() async {
    final j = await get('/api/data-recipe/recipes');
    if (j is List) {
      return [for (final e in j) if (e is Map) Map<String, dynamic>.from(e)];
    }
    if (j is Map && j['recipes'] is List) {
      return [for (final e in j['recipes'] as List) if (e is Map) Map<String, dynamic>.from(e)];
    }
    return const [];
  }

  Future<Map<String, dynamic>> fetchRecipe(String recipeId) async {
    final j = await get('/api/data-recipe/recipes/$recipeId');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// Returns null when no job is running (the server answers 404 "no job").
  Future<Map<String, dynamic>?> fetchCurrentJob() async {
    try {
      final j = await get('/api/data-recipe/jobs/current');
      if (j is Map) return Map<String, dynamic>.from(j);
      return null;
    } on StudioApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<void> cancelJob(String jobId) async {
    await post('/api/data-recipe/jobs/$jobId/cancel');
  }
}

String _str(Map<String, dynamic> m, List<String> keys, [String fallback = '']) {
  for (final k in keys) {
    final v = m[k];
    if (v != null && v.toString().isNotEmpty) return v.toString();
  }
  return fallback;
}

num? _num(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is num) return v;
    if (v is String) {
      final parsed = num.tryParse(v);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

Object? _firstPresent(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v != null && v.toString().isNotEmpty) return v;
  }
  return null;
}

/// Walks [payload] recursively and counts list-valued entries under the given
/// keys (nodes / blocks / steps / columns / fields / outputs). The recipe
/// payload schema is opaque, so this is a best-effort summary.
Map<String, int> _countPayloadLists(dynamic node, List<String> keys, Map<String, int> counts) {
  if (node is Map) {
    for (final e in node.entries) {
      if (keys.contains(e.key) && e.value is List) {
        counts[e.key] = (counts[e.key] ?? 0) + (e.value as List).length;
      }
      _countPayloadLists(e.value, keys, counts);
    }
  } else if (node is List) {
    for (final item in node) {
      _countPayloadLists(item, keys, counts);
    }
  }
  return counts;
}

/// Formats a server timestamp that may be epoch milliseconds, epoch
/// seconds, or an ISO-8601 string. Returns '—' when unparseable.
String _formatEpochMs(Object? v) {
  if (v == null) return '—';
  DateTime? dt;
  if (v is num) {
    if (v == 0) return '—';
    // Epoch seconds are ~1.7e9; milliseconds are ~1.7e12.
    dt = DateTime.fromMillisecondsSinceEpoch(v < 1e11 ? (v * 1000).toInt() : v.toInt());
  } else if (v is String) {
    dt = DateTime.tryParse(v.trim());
    if (dt == null) {
      final asNum = num.tryParse(v.trim());
      if (asNum != null && asNum > 0) {
        dt = DateTime.fromMillisecondsSinceEpoch(asNum < 1e11 ? (asNum * 1000).toInt() : asNum.toInt());
      }
    }
  }
  if (dt == null) return '—';
  return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

class RecipesPage extends StatefulWidget {
  const RecipesPage({super.key});

  @override
  State<RecipesPage> createState() => _RecipesPageState();
}

class _RecipesPageState extends State<RecipesPage> {
  List<Map<String, dynamic>> _recipes = [];
  Map<String, dynamic>? _job;
  bool _loading = true;
  bool _jobBusy = false;
  String? _error;
  Timer? _jobPoll;

  @override
  void initState() {
    super.initState();
    _refresh();
    _jobPoll = Timer.periodic(const Duration(seconds: 5), (_) => _refreshJobQuiet());
  }

  @override
  void dispose() {
    _jobPoll?.cancel();
    super.dispose();
  }

  Future<void> _refreshJobQuiet() async {
    final api = context.read<AppState>().api;
    if (api == null || !mounted) return;
    try {
      final job = await api.fetchCurrentJob();
      if (!mounted) return;
      setState(() => _job = job);
    } catch (_) {
      // Keep the last known job state on transient errors.
    }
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
      final results = await Future.wait([api.fetchRecipes(), api.fetchCurrentJob()]);
      if (!mounted) return;
      setState(() {
        _recipes = results[0] as List<Map<String, dynamic>>;
        _job = results[1] as Map<String, dynamic>?;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : 'Failed to load: $e';
      });
    }
  }

  Future<void> _cancelJob() async {
    final job = _job;
    if (job == null) return;
    final jobId = _str(job, const ['job_id', 'jobId', 'id']);
    if (jobId.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this job?'),
        content: const Text('The running data-recipe job will be stopped.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep running')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel job')),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    setState(() => _jobBusy = true);
    final api = context.read<AppState>().api;
    if (api == null) {
      if (mounted) setState(() => _jobBusy = false);
      return;
    }
    try {
      await api.cancelJob(jobId);
      if (!mounted) return;
      toast(context, 'Job cancellation requested');
      await _refreshJobQuiet();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Cancel failed: $e');
    } finally {
      if (mounted) setState(() => _jobBusy = false);
    }
  }

  Future<void> _openDetail(Map<String, dynamic> recipe) async {
    final id = _str(recipe, const ['id', 'recipe_id', 'recipeId']);
    if (id.isEmpty) return;
    Map<String, dynamic> detail = recipe;
    try {
      final api = context.read<AppState>().api;
      if (api != null) {
        final fetched = await api.fetchRecipe(id);
        if (fetched.isNotEmpty) detail = fetched;
      }
    } catch (_) {
      // Fall back to the list entry if the detail fetch fails.
    }
    if (!mounted) return;
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _RecipeDetailSheet(recipe: detail),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Recipes')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: ErrorBox(_error!, onRetry: _refresh),
                )
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: [
                      if (_job != null) _CurrentJobCard(job: _job!, busy: _jobBusy, onCancel: _cancelJob),
                      const SectionHeader('Saved recipes'),
                      if (_recipes.isEmpty)
                        const EmptyState(
                          icon: Icons.account_tree_outlined,
                          title: 'No recipes yet',
                          message: 'Data recipes created on the server will appear here.',
                        )
                      else
                        for (final r in _recipes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _RecipeCard(recipe: r, onTap: () => _openDetail(r)),
                          ),
                    ],
                  ),
                ),
    );
  }
}

class _CurrentJobCard extends StatelessWidget {
  final Map<String, dynamic> job;
  final bool busy;
  final VoidCallback onCancel;

  const _CurrentJobCard({required this.job, required this.busy, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final status = _str(job, const ['status', 'state', 'phase'], 'running').toLowerCase();
    final label = status.isEmpty ? 'Running' : status[0].toUpperCase() + status.substring(1);
    final Color color;
    if (status == 'running' || status == 'in_progress' || status == 'in-progress' || status == 'active') {
      color = StudioColors.info;
    } else if (status == 'complete' || status == 'completed' || status == 'done' || status == 'success' || status == 'succeeded') {
      color = StudioColors.success;
    } else if (status == 'error' || status == 'failed' || status == 'failure') {
      color = StudioColors.danger;
    } else if (status == 'cancelled' || status == 'canceled') {
      color = StudioColors.warning;
    } else {
      color = StudioColors.info;
    }
    final progress = _num(job, const ['progress', 'progress_pct', 'percent', 'percentage']);
    final progress01 = progress == null
        ? null
        : (progress > 1 ? progress / 100 : progress.toDouble());
    final recipeName = _str(job, const ['recipe_name', 'name', 'recipeName']);
    final jobId = _str(job, const ['job_id', 'jobId', 'id']);
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  recipeName.isNotEmpty ? recipeName : 'Current job',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
              StatusPill(label: label, color: color, pulse: status == 'running' || status == 'in_progress'),
            ],
          ),
          const SizedBox(height: 8),
          if (progress01 != null) ...[
            StudioBar(value: progress01, color: color, height: 6),
            const SizedBox(height: 8),
          ],
          if (jobId.isNotEmpty)
            Text(
              'Job $jobId',
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
            ),
          if (jobId.isNotEmpty) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: busy ? null : onCancel,
                icon: busy
                    ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.stop_circle_outlined, size: 17),
                label: const Text('Cancel job'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RecipeCard extends StatelessWidget {
  final Map<String, dynamic> recipe;
  final VoidCallback onTap;

  const _RecipeCard({required this.recipe, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(recipe, const ['name', 'title'], 'Untitled recipe');
    final updated = _firstPresent(recipe, const ['updatedAt', 'updated_at', 'updated']);
    final created = _firstPresent(recipe, const ['createdAt', 'created_at', 'created']);
    final subtitle = updated != null
        ? 'Updated ${_formatEpochMs(updated)}'
        : created != null
            ? 'Created ${_formatEpochMs(created)}'
            : _str(recipe, const ['id']);
    return StudioCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.account_tree_outlined, size: 19, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurface.withValues(alpha: 0.35)),
        ],
      ),
    );
  }
}

class _RecipeDetailSheet extends StatelessWidget {
  final Map<String, dynamic> recipe;

  const _RecipeDetailSheet({required this.recipe});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(recipe, const ['name', 'title'], 'Untitled recipe');
    final payload = recipe['payload'];
    final counts = _countPayloadLists(
      payload,
      const ['nodes', 'blocks', 'steps', 'columns', 'fields', 'outputs'],
      <String, int>{},
    );
    final payloadKeys = payload is Map ? payload.keys.map((k) => k.toString()).toList() : const <String>[];
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          KVRow('ID', _str(recipe, const ['id', 'recipe_id', 'recipeId'])),
          if (_firstPresent(recipe, const ['createdAt', 'created_at', 'created']) != null)
            KVRow('Created', _formatEpochMs(_firstPresent(recipe, const ['createdAt', 'created_at', 'created']))),
          if (_firstPresent(recipe, const ['updatedAt', 'updated_at', 'updated']) != null)
            KVRow('Updated', _formatEpochMs(_firstPresent(recipe, const ['updatedAt', 'updated_at', 'updated']))),
          if (_str(recipe, const ['learningRecipeId', 'learning_recipe_id']).isNotEmpty)
            KVRow('Learning recipe', _str(recipe, const ['learningRecipeTitle', 'learning_recipe_title', 'learningRecipeId'])),
          const SizedBox(height: 6),
          const Text('Structure', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          if (counts.isEmpty)
            Text(
              'No node or column details were returned for this recipe.',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.6)),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in counts.entries)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${e.key}: ${e.value}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
              ],
            ),
          if (payloadKeys.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Payload sections: ${payloadKeys.join(', ')}',
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
            ),
          ],
        ],
      ),
    );
  }
}
