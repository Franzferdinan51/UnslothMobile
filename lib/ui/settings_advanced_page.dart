import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Server-side Studio settings: web search, limits, network access and
/// backups. Reads and writes go through [StudioApi] with the paired
/// credential; sections the server rejects (403/404) render as
/// "Not available on this server" instead of crashing.
class SettingsAdvancedPage extends StatefulWidget {
  const SettingsAdvancedPage({super.key});

  @override
  State<SettingsAdvancedPage> createState() => _SettingsAdvancedPageState();
}

extension _SettingsApi on StudioApi {
  Future<Map<String, dynamic>> _asMap(Future<dynamic> call) async {
    final j = await call;
    if (j is Map) return Map<String, dynamic>.from(j);
    throw StudioApiException('Unexpected response from server');
  }

  Future<Map<String, dynamic>> webSearch() => _asMap(get('/api/settings/web-search'));
  Future<Map<String, dynamic>> tokenLimit() => _asMap(get('/api/settings/token-limit'));
  Future<Map<String, dynamic>> toolResultLimit() => _asMap(get('/api/settings/tool-result-limit'));
  Future<Map<String, dynamic>> uploadLimit() => _asMap(get('/api/settings/upload-limit'));
  Future<Map<String, dynamic>> downloadSpeedLimit() => _asMap(get('/api/settings/download-speed-limit'));
  Future<Map<String, dynamic>> vramBudget() => _asMap(get('/api/settings/vram-budget'));
  Future<Map<String, dynamic>> lanAccess() => _asMap(get('/api/settings/lan-access'));
  Future<Map<String, dynamic>> remoteAccess() => _asMap(get('/api/settings/remote-access'));
  Future<Map<String, dynamic>> backupSettings() => _asMap(get('/api/backup/settings'));
  Future<Map<String, dynamic>> chatPreferences() => _asMap(get('/api/settings/chat-preferences'));
  Future<Map<String, dynamic>> chatMemory() => _asMap(get('/api/settings/chat-memory'));
}

class _SettingsAdvancedPageState extends State<SettingsAdvancedPage> {
  bool _loading = true;
  final Map<String, Map<String, dynamic>> _data = {};
  final Set<String> _unavailable = {};
  final Map<String, String> _unavailableWhy = {};
  final Map<String, String> _errors = {};

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  StudioApi? get _api => context.read<AppState>().api;

  Future<void> _fetch(String key, Future<Map<String, dynamic>> Function(StudioApi) call) async {
    final api = _api;
    if (api == null) return;
    try {
      final j = await call(api);
      _data[key] = j;
      _unavailable.remove(key);
      _errors.remove(key);
    } on StudioApiException catch (e) {
      if (e.status == 403 || e.status == 404) {
        _unavailable.add(key);
        _unavailableWhy[key] = e.message;
        _data.remove(key);
      } else {
        _errors[key] = e.message;
      }
    } catch (e) {
      _errors[key] = e.toString();
    }
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    await Future.wait([
      _fetch('webSearch', (a) => a.webSearch()),
      _fetch('tokenLimit', (a) => a.tokenLimit()),
      _fetch('toolResult', (a) => a.toolResultLimit()),
      _fetch('upload', (a) => a.uploadLimit()),
      _fetch('downloadSpeed', (a) => a.downloadSpeedLimit()),
      _fetch('vram', (a) => a.vramBudget()),
      _fetch('lan', (a) => a.lanAccess()),
      _fetch('remote', (a) => a.remoteAccess()),
      _fetch('backup', (a) => a.backupSettings()),
      _fetch('chatPreferences', (a) => a.chatPreferences()),
      _fetch('chatMemory', (a) => a.chatMemory()),
    ]);
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _refresh(String key, Future<Map<String, dynamic>> Function(StudioApi) call) async {
    final api = _api;
    if (api == null) return;
    try {
      final j = await call(api);
      if (!mounted) return;
      setState(() {
        _data[key] = j;
        _unavailable.remove(key);
        _unavailableWhy.remove(key);
        _errors.remove(key);
      });
    } on StudioApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Could not refresh: $e');
    }
  }

  // --- parsing helpers -------------------------------------------------------

  static num? _num(Object? v) => v is num ? v : (v is String ? num.tryParse(v) : null);
  static int? _int(Object? v) {
    final n = _num(v);
    return n?.toInt();
  }

  static bool _bool(Object? v) => v == true;
  static String _str(Object? v, [String fallback = '—']) => v == null || v.toString().isEmpty ? fallback : v.toString();
  static List<String> _strList(Object? v) {
    if (v is List) return v.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    return const [];
  }

  static String _fmtNum(num? v) => v == null ? 'Unlimited' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());

  // --- dialogs ---------------------------------------------------------------

  Future<bool> _confirmEnable(String kind) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Enable $kind access?'),
        content: Text(
          kind == 'LAN'
              ? 'This makes Studio reachable from other devices on your local network. '
                  'Anyone on that network who can reach it may be able to use your models and tools. '
                  'Only enable it on a network you trust.'
              : 'This exposes Studio through a public Cloudflare tunnel, so it is reachable from the internet. '
                  'Anyone with the URL may be able to use your models and tools. '
                  'Only enable it when you intend to share access publicly.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: StudioColors.warning),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Enable $kind'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Generic numeric edit sheet. Returns the parsed value, null if cancelled,
  /// or the string '__unlimited__' when [allowNull] and Save is pressed with
  /// an empty field (meaning: clear the value / unlimited).
  Future<dynamic> _editNumber({
    required String title,
    required String label,
    required String initial,
    required num min,
    required num max,
    bool isDouble = false,
    bool allowNull = false,
  }) async {
    final controller = TextEditingController(text: initial);
    String? error;
    final result = await showStudioSheet<dynamic>( scroll: true,
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: label,
                  hintText: allowNull ? 'Leave empty for unlimited' : null,
                  errorText: error,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  const Spacer(),
                  FilledButton(
                    onPressed: () {
                      final text = controller.text.trim();
                      if (text.isEmpty && allowNull) {
                        Navigator.pop(ctx, '__unlimited__');
                        return;
                      }
                      final parsed = isDouble ? double.tryParse(text) : int.tryParse(text);
                      if (parsed == null || parsed < min || parsed > max) {
                        setSheetState(() => error = 'Enter a number between $min and $max.');
                        return;
                      }
                      Navigator.pop(ctx, parsed);
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  // --- save helpers ----------------------------------------------------------

  Future<void> _putAndRefresh(
    String key,
    Future<Map<String, dynamic>> Function(StudioApi) fetch,
    Future<dynamic> Function(StudioApi) put,
    String successMessage,
  ) async {
    final api = _api;
    if (api == null) return;
    try {
      await put(api);
      await _refresh(key, fetch);
      if (mounted) toast(context, successMessage);
    } on StudioApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Save failed: $e');
    }
  }

  // --- build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_api == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Advanced settings')),
        body: const EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Not connected',
          message: 'Pair a server first, then advanced settings will appear here.',
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Advanced settings'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: _loadAll,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadAll,
              child: ListView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
                children: [
                  _webSearchSection(),
                  _chatSection(),
                  _limitsSection(),
                  _networkSection(),
                  _backupSection(),
                ],
              ),
            ),
    );
  }

  Widget _unavailableCard(String title, IconData icon, {String? key}) {
    final why = key == null ? null : _unavailableWhy[key];
    // Server 403 messages read 'X requires a UI session.' / 'Backups can only be
    // managed from the Unsloth UI, not with an API key.' — show that instead of
    // a vague 'not available' when we have it.
    final detail = (why != null && why.isNotEmpty) ? why : 'Not available on this server';
    final isSession = detail.contains('UI session') || detail.contains('API key');
    return StudioCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(isSession ? Icons.lock_outline_rounded : icon, size: 18, color: context.colors.onSurface.withValues(alpha: 0.5)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(fontSize: 12, height: 1.35, color: context.colors.onSurface.withValues(alpha: 0.6)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorCard(String key, VoidCallback onRetry) {
    final msg = _errors[key];
    if (msg == null) return const SizedBox.shrink();
    return ErrorBox(msg, onRetry: onRetry);
  }

  // --- Web search ------------------------------------------------------------

  Widget _webSearchSection() {
    final d = _data['webSearch'];
    if (_unavailable.contains('webSearch')) return const SectionHeader('Web search');
    if (d == null) {
      return Column(children: [
        const SectionHeader('Web search'),
        _errorCard('webSearch', _loadAll),
      ]);
    }
    final maxResults = _int(d['max_results']);
    final blocked = _strList(d['blocked_sites']);
    final canEdit = _bool(d['can_edit']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Web search'),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('Search results', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  StatusPill(
                    label: canEdit ? 'Editable' : 'Read-only',
                    color: canEdit ? StudioColors.success : StudioColors.warning,
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _editWebSearch,
                    icon: const Icon(Icons.edit_rounded, size: 16),
                    label: const Text('Edit'),
                  ),
                ],
              ),
              KVRow('Max results', '${maxResults ?? '—'}'),
              KVRow('Default', '${_int(d['default_max_results']) ?? '—'}'),
              KVRow('Blocked sites', blocked.isEmpty ? 'None' : blocked.join(', ')),
              if (!canEdit)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'The server reports this setting as read-only for API-key access; edits may be rejected.',
                    style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editWebSearch() async {
    final d = _data['webSearch'];
    if (d == null) return;
    final maxCtrl = TextEditingController(text: '${_int(d['max_results']) ?? 5}');
    final blockedCtrl = TextEditingController(text: _strList(d['blocked_sites']).join(', '));
    String? error;
    final payload = await showStudioSheet<Map<String, dynamic>>( scroll: true,
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Web search', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              TextField(
                controller: maxCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Max results'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: blockedCtrl,
                decoration: const InputDecoration(labelText: 'Blocked sites (comma-separated)'),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(error!, style: const TextStyle(color: StudioColors.danger, fontSize: 12.5)),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  const Spacer(),
                  FilledButton(
                    onPressed: () {
                      final v = int.tryParse(maxCtrl.text.trim());
                      if (v == null || v < 1) {
                        setSheetState(() => error = 'Max results must be a positive integer.');
                        return;
                      }
                      final blocked = blockedCtrl.text
                          .split(',')
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .toList();
                      Navigator.pop(ctx, {'max_results': v, 'blocked_sites': blocked});
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    maxCtrl.dispose();
    blockedCtrl.dispose();
    if (payload == null || !mounted) return;
    await _putAndRefresh(
      'webSearch',
      (a) => a.webSearch(),
      (a) => a.put('/api/settings/web-search', payload),
      'Web search settings saved',
    );
  }

  // --- Chat ------------------------------------------------------------------

  Widget _chatSection() {
    final prefs = _data['chatPreferences'];
    final mem = _data['chatMemory'];
    if (_unavailable.contains('chatPreferences') && _unavailable.contains('chatMemory')) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader('Chat'),
          _unavailableCard('Chat settings', Icons.chat_rounded, key: 'chatPreferences'),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Chat'),
        if (prefs != null)
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('Model disclaimer', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Switch(
                      value: _bool(prefs['show_model_disclaimer']),
                      onChanged: (v) => _toggleChatPreference(v),
                    ),
                  ],
                ),
                Text(
                  'Show the model disclaimer in chat.',
                  style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
                ),
              ],
            ),
          ),
        if (mem != null) ...[
          const SizedBox(height: 10),
          StudioCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('Chat memory', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    StatusPill(
                      label: _bool(mem['enabled']) ? 'Enabled' : 'Disabled',
                      color: _bool(mem['enabled']) ? StudioColors.success : StudioColors.warning,
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: _editChatMemory,
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: const Text('Edit'),
                    ),
                  ],
                ),
                if (_str(mem['text'], '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _str(mem['text']),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.4, color: context.colors.onSurface.withValues(alpha: 0.7)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _toggleChatPreference(bool value) async {
    final api = _api;
    if (api == null) return;
    try {
      await api.put('/api/settings/chat-preferences', {'show_model_disclaimer': value});
      await _refresh('chatPreferences', (a) => a.chatPreferences());
      if (mounted) toast(context, 'Chat preference saved');
    } on StudioApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Save failed: $e');
    }
  }

  Future<void> _editChatMemory() async {
    final d = _data['chatMemory'];
    if (d == null) return;
    var enabled = _bool(d['enabled']);
    final textCtrl = TextEditingController(text: _str(d['text'], ''));
    final baseCtrl = TextEditingController(text: _str(d['base_text'], ''));
    final payload = await showStudioSheet<Map<String, dynamic>>(
      scroll: true,
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Chat memory', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enabled'),
                value: enabled,
                onChanged: (v) => setSheetState(() => enabled = v),
              ),
              TextField(
                controller: textCtrl,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Memory text'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: baseCtrl,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Base text'),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, {
                      'enabled': enabled,
                      'text': textCtrl.text,
                      'base_text': baseCtrl.text,
                    }),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    textCtrl.dispose();
    baseCtrl.dispose();
    if (payload == null || !mounted) return;
    await _putAndRefresh(
      'chatMemory',
      (a) => a.chatMemory(),
      (a) => a.put('/api/settings/chat-memory', payload),
      'Chat memory saved',
    );
  }

  // --- Limits ----------------------------------------------------------------

  Widget _limitsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Limits'),
        _tokenLimitCard(),
        const SizedBox(height: 10),
        _toolResultCard(),
        const SizedBox(height: 10),
        _uploadCard(),
        const SizedBox(height: 10),
        _downloadSpeedCard(),
        const SizedBox(height: 10),
        _vramCard(),
      ],
    );
  }

  Widget _tokenLimitCard() {
    if (_unavailable.contains('tokenLimit')) return _unavailableCard('Token limit', Icons.token_rounded, key: 'tokenLimit');
    final d = _data['tokenLimit'];
    if (d == null) return _errorCard('tokenLimit', _loadAll);
    final enabled = _bool(d['enabled']);
    final meters = d['meters'] is List ? (d['meters'] as List) : const [];
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Token limit', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              StatusPill(
                label: enabled ? 'Enabled' : 'Disabled',
                color: enabled ? StudioColors.success : StudioColors.warning,
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: _editTokenLimit,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Edit'),
              ),
            ],
          ),
          KVRow('Period', _str(d['period'])),
          KVRow('Counting', _str(d['counting'])),
          KVRow('Time zone', _str(d['time_zone'])),
          KVRow('Separate local / cloud', _bool(d['separate']) ? 'Yes' : 'No'),
          KVRow('Tokens', _fmtNum(_num(d['tokens']))),
          KVRow('Local tokens', _fmtNum(_num(d['local_tokens']))),
          KVRow('Cloud tokens', _fmtNum(_num(d['cloud_tokens']))),
          if (meters.isNotEmpty)
            KVRow(
              'Usage',
              meters.map((m) {
                if (m is Map) {
                  final used = _num(m['used']);
                  final limit = _num(m['limit']);
                  return '${m['scope'] ?? ''}: ${used ?? 0}${limit != null ? ' / $limit' : ''}';
                }
                return '';
              }).join(' · '),
            ),
          if (_bool(d['has_password']))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'A password protects changes to this limit.',
                style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.55)),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _editTokenLimit() async {
    final d = _data['tokenLimit'];
    if (d == null) return;
    var enabled = _bool(d['enabled']);
    var period = _str(d['period'], 'daily');
    if (!['daily', 'weekly', 'monthly'].contains(period)) period = 'daily';
    var counting = _str(d['counting'], 'all');
    if (!['all', 'new'].contains(counting)) counting = 'all';
    var separate = _bool(d['separate']);
    final tokensCtrl = TextEditingController(text: d['tokens'] == null ? '' : '${_int(d['tokens'])}');
    final localCtrl = TextEditingController(text: d['local_tokens'] == null ? '' : '${_int(d['local_tokens'])}');
    final cloudCtrl = TextEditingController(text: d['cloud_tokens'] == null ? '' : '${_int(d['cloud_tokens'])}');
    String? error;
    final payload = await showStudioSheet<Map<String, dynamic>>( scroll: true,
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Token limit', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enabled'),
                value: enabled,
                onChanged: (v) => setSheetState(() => enabled = v),
              ),
              DropdownButtonFormField<String>(
                initialValue: period,
                decoration: const InputDecoration(labelText: 'Period'),
                items: const [
                  DropdownMenuItem(value: 'daily', child: Text('Daily')),
                  DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
                  DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
                ],
                onChanged: (v) => setSheetState(() => period = v ?? period),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: counting,
                decoration: const InputDecoration(labelText: 'Counting'),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('All tokens')),
                  DropdownMenuItem(value: 'new', child: Text('New tokens only')),
                ],
                onChanged: (v) => setSheetState(() => counting = v ?? counting),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Separate local and cloud'),
                value: separate,
                onChanged: (v) => setSheetState(() => separate = v),
              ),
              TextField(
                controller: tokensCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Tokens (leave empty for no cap)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: localCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Local tokens'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: cloudCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Cloud tokens'),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(error!, style: const TextStyle(color: StudioColors.danger, fontSize: 12.5)),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  const Spacer(),
                  FilledButton(
                    onPressed: () {
                      int? parse(String t) => t.trim().isEmpty ? null : int.tryParse(t.trim());
                      final tokens = parse(tokensCtrl.text);
                      final local = parse(localCtrl.text);
                      final cloud = parse(cloudCtrl.text);
                      if ((tokens != null && tokens < 1) ||
                          (local != null && local < 1) ||
                          (cloud != null && cloud < 1)) {
                        setSheetState(() => error = 'Token values must be positive integers.');
                        return;
                      }
                      if (enabled && tokens == null && local == null && cloud == null) {
                        setSheetState(() => error = 'Set a token cap when the limit is enabled.');
                        return;
                      }
                      Navigator.pop(ctx, {
                        'enabled': enabled,
                        'period': period,
                        'counting': counting,
                        'separate': separate,
                        'tokens': tokens,
                        'local_tokens': local,
                        'cloud_tokens': cloud,
                        // Preserve the server's time zone on edit; the PUT
                        // schema accepts it, and omitting it could reset it.
                        if (d['time_zone'] != null) 'time_zone': d['time_zone'],
                      });
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    tokensCtrl.dispose();
    localCtrl.dispose();
    cloudCtrl.dispose();
    if (payload == null || !mounted) return;
    await _putAndRefresh(
      'tokenLimit',
      (a) => a.tokenLimit(),
      (a) => a.put('/api/settings/token-limit', payload),
      'Token limit saved',
    );
  }

  Widget _toolResultCard() {
    if (_unavailable.contains('toolResult')) return _unavailableCard('Tool result limit', Icons.text_fields_rounded, key: 'toolResult');
    final d = _data['toolResult'];
    if (d == null) return _errorCard('toolResult', _loadAll);
    final locked = _bool(d['locked_by_environment']);
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Tool result limit', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              if (locked) const StatusPill(label: 'Locked by environment', color: StudioColors.warning),
              TextButton.icon(
                onPressed: locked ? null : _editToolResult,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Edit'),
              ),
            ],
          ),
          KVRow('Max characters', '${_int(d['max_chars']) ?? '—'}'),
          KVRow('Default', '${_int(d['default_chars']) ?? '—'}'),
          KVRow('Allowed range', '${_int(d['min_chars']) ?? '—'} – ${_int(d['max_allowed_chars']) ?? '—'}'),
        ],
      ),
    );
  }

  Future<void> _editToolResult() async {
    final d = _data['toolResult'];
    if (d == null) return;
    final v = await _editNumber(
      title: 'Tool result limit',
      label: 'Max characters',
      initial: '${_int(d['max_chars']) ?? 16000}',
      min: _num(d['min_chars']) ?? 2000,
      max: _num(d['max_allowed_chars']) ?? 200000,
    );
    if (v == null || !mounted) return;
    await _putAndRefresh(
      'toolResult',
      (a) => a.toolResultLimit(),
      (a) => a.put('/api/settings/tool-result-limit', {'max_chars': v.toInt()}),
      'Tool result limit saved',
    );
  }

  Widget _uploadCard() {
    if (_unavailable.contains('upload')) return _unavailableCard('Upload limit', Icons.upload_rounded, key: 'upload');
    final d = _data['upload'];
    if (d == null) return _errorCard('upload', _loadAll);
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Upload limit', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              TextButton.icon(
                onPressed: _editUpload,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Edit'),
              ),
            ],
          ),
          KVRow('Max upload', _str(d['max_upload_size_label'], '${_int(d['max_upload_size_mb'])} MB')),
          KVRow('Max upload (MB)', '${_int(d['max_upload_size_mb']) ?? '—'}'),
          KVRow('Allowed range', '${_int(d['min_upload_size_mb']) ?? '—'} – ${_int(d['max_allowed_upload_size_mb']) ?? '—'} MB'),
          if (d['audio_input_max_bytes'] != null)
            KVRow('Audio input max', Fmt.bytes(_num(d['audio_input_max_bytes']) ?? 0)),
        ],
      ),
    );
  }

  Future<void> _editUpload() async {
    final d = _data['upload'];
    if (d == null) return;
    final v = await _editNumber(
      title: 'Upload limit',
      label: 'Max upload size (MB)',
      initial: '${_int(d['max_upload_size_mb']) ?? 500}',
      min: _num(d['min_upload_size_mb']) ?? 1,
      max: _num(d['max_allowed_upload_size_mb']) ?? 8192,
    );
    if (v == null || !mounted) return;
    await _putAndRefresh(
      'upload',
      (a) => a.uploadLimit(),
      (a) => a.put('/api/settings/upload-limit', {'max_upload_size_mb': v.toInt()}),
      'Upload limit saved',
    );
  }

  Widget _downloadSpeedCard() {
    if (_unavailable.contains('downloadSpeed')) return _unavailableCard('Download speed limit', Icons.download_rounded, key: 'downloadSpeed');
    final d = _data['downloadSpeed'];
    if (d == null) return _errorCard('downloadSpeed', _loadAll);
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Download speed limit', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              TextButton.icon(
                onPressed: _editDownloadSpeed,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Edit'),
              ),
            ],
          ),
          KVRow('Limit', d['mbps'] == null ? 'Unlimited' : '${_fmtNum(_num(d['mbps']))} Mbps'),
        ],
      ),
    );
  }

  Future<void> _editDownloadSpeed() async {
    final d = _data['downloadSpeed'];
    if (d == null) return;
    final v = await _editNumber(
      title: 'Download speed limit',
      label: 'Mbps (leave empty for unlimited)',
      initial: d['mbps'] == null ? '' : _fmtNum(_num(d['mbps'])),
      min: 0,
      max: 100000,
      isDouble: true,
      allowNull: true,
    );
    if (!mounted) return;
    if (v == null) return; // Cancelled.
    if (v == '__unlimited__') {
      await _putAndRefresh(
        'downloadSpeed',
        (a) => a.downloadSpeedLimit(),
        (a) => a.put('/api/settings/download-speed-limit', {'mbps': null}),
        'Download speed limit cleared (unlimited)',
      );
      return;
    }
    if (v is! num) return;
    await _putAndRefresh(
      'downloadSpeed',
      (a) => a.downloadSpeedLimit(),
      (a) => a.put('/api/settings/download-speed-limit', {'mbps': v}),
      'Download speed limit saved',
    );
  }

  Widget _vramCard() {
    if (_unavailable.contains('vram')) return _unavailableCard('VRAM budget', Icons.memory_rounded, key: 'vram');
    final d = _data['vram'];
    if (d == null) return _errorCard('vram', _loadAll);
    final fraction = _num(d['fraction']);
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('VRAM budget', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              if (_bool(d['reload_required']))
                const StatusPill(label: 'Reload required', color: StudioColors.warning),
              TextButton.icon(
                onPressed: _editVram,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Edit'),
              ),
            ],
          ),
          KVRow('Fraction of VRAM', fraction == null ? '—' : '${(fraction * 100).toStringAsFixed(1)}% ($fraction)'),
          KVRow('Default', '${_num(d['default_fraction']) ?? '—'}'),
          KVRow('Allowed range', '${_num(d['min_fraction']) ?? '—'} – ${_num(d['max_fraction']) ?? '—'}'),
          if (d['moe_reserve_mib'] != null) KVRow('MoE reserve', '${_int(d['moe_reserve_mib'])} MiB'),
        ],
      ),
    );
  }

  Future<void> _editVram() async {
    final d = _data['vram'];
    if (d == null) return;
    final v = await _editNumber(
      title: 'VRAM budget',
      label: 'Fraction (0.1 – 1.0)',
      initial: '${_num(d['fraction']) ?? 0.97}',
      min: _num(d['min_fraction']) ?? 0.1,
      max: _num(d['max_fraction']) ?? 1.0,
      isDouble: true,
    );
    if (v == null || !mounted) return;
    await _putAndRefresh(
      'vram',
      (a) => a.vramBudget(),
      (a) => a.put('/api/settings/vram-budget', {'fraction': v}),
      'VRAM budget saved',
    );
  }

  // --- Network access ---------------------------------------------------------

  Widget _networkSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Network access'),
        _lanCard(),
        const SizedBox(height: 10),
        _remoteCard(),
      ],
    );
  }

  Color _stateColor(String state) {
    switch (state) {
      case 'online':
        return StudioColors.success;
      case 'error':
        return StudioColors.danger;
      case 'starting':
      case 'stopping':
        return StudioColors.warning;
      default:
        return StudioColors.info;
    }
  }

  Widget _lanCard() {
    if (_unavailable.contains('lan')) return _unavailableCard('LAN access', Icons.lan_rounded, key: 'lan');
    final d = _data['lan'];
    if (d == null) return _errorCard('lan', _loadAll);
    final state = _str(d['state'], 'off');
    final urls = _strList(d['urls']);
    final canStart = _bool(d['can_start']);
    final canStop = _bool(d['can_stop']);
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('LAN access', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              StatusPill(label: state, color: _stateColor(state)),
            ],
          ),
          const SizedBox(height: 6),
          if (urls.isNotEmpty) ...[
            for (final u in urls) SelectableText(u, style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace')),
            const SizedBox(height: 4),
          ],
          KVRow('Active port', '${_int(d['active_port']) ?? '—'}'),
          KVRow('Configured port', '${_int(d['configured_port']) ?? '—'}'),
          KVRow('Auto-start', _bool(d['auto_start']) ? 'Yes' : 'No'),
          if (d['error'] != null) KVRow('Error', _str(d['error'])),
          if (d['block_reason'] != null) KVRow('Blocked', _str(d['block_reason'])),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: canStart ? () => _lanAction('start') : null,
                icon: const Icon(Icons.play_arrow_rounded, size: 16),
                label: const Text('Start'),
              ),
              OutlinedButton.icon(
                onPressed: canStop ? () => _lanAction('stop') : null,
                icon: const Icon(Icons.stop_rounded, size: 16),
                label: const Text('Stop'),
              ),
              OutlinedButton.icon(
                onPressed: () => _lanAction('restart'),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Restart'),
              ),
              OutlinedButton.icon(
                onPressed: _editLanPort,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Port'),
              ),
              OutlinedButton.icon(
                onPressed: _editLanAddresses,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Addresses'),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto-start on launch', style: TextStyle(fontSize: 13)),
            value: _bool(d['auto_start']),
            onChanged: (v) async {
              if (v && !await _confirmEnable('LAN')) return;
              await _putAndRefresh(
                'lan',
                (a) => a.lanAccess(),
                (a) => a.put('/api/settings/lan-access/auto-start', {'enabled': v}),
                v ? 'LAN auto-start enabled' : 'LAN auto-start disabled',
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _lanAction(String action) async {
    if (action == 'start' && !await _confirmEnable('LAN')) return;
    final api = _api;
    if (api == null) return;
    try {
      await api.post('/api/settings/lan-access/$action');
      await _refresh('lan', (a) => a.lanAccess());
      if (mounted) toast(context, 'LAN access $action requested');
    } on StudioApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'LAN $action failed: $e');
    }
  }

  Future<void> _editLanPort() async {
    final d = _data['lan'];
    if (d == null) return;
    final v = await _editNumber(
      title: 'LAN port',
      label: 'Port',
      initial: '${_int(d['configured_port']) ?? _int(d['active_port']) ?? 8888}',
      min: 1,
      max: 65535,
    );
    if (v == null || !mounted) return;
    await _putAndRefresh(
      'lan',
      (a) => a.lanAccess(),
      (a) => a.put('/api/settings/lan-access/port', {'port': v.toInt()}),
      'LAN port saved',
    );
  }

  Future<void> _editLanAddresses() async {
    final d = _data['lan'];
    if (d == null) return;
    final initial = _strList(d['configured_addresses']).join(', ');
    final controller = TextEditingController(text: initial);
    final result = await showStudioSheet<List<String>>( scroll: true,
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('LAN addresses', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(labelText: 'Addresses (comma-separated)'),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(
                    ctx,
                    controller.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
                  ),
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    await _putAndRefresh(
      'lan',
      (a) => a.lanAccess(),
      (a) => a.put('/api/settings/lan-access/addresses', {'addresses': result}),
      'LAN addresses saved',
    );
  }

  Widget _remoteCard() {
    if (_unavailable.contains('remote')) return _unavailableCard('Remote access', Icons.cloud_rounded, key: 'remote');
    final d = _data['remote'];
    if (d == null) return _errorCard('remote', _loadAll);
    final state = _str(d['state'], 'off');
    final canStart = _bool(d['can_start']);
    final canStop = _bool(d['can_stop']);
    return StudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Remote access (Cloudflare tunnel)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              StatusPill(label: state, color: _stateColor(state)),
            ],
          ),
          const SizedBox(height: 6),
          if (d['url'] != null) SelectableText(_str(d['url']), style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace')),
          KVRow('Available', _bool(d['available']) ? 'Yes' : 'No'),
          KVRow('Auto-start', _bool(d['auto_start']) ? 'Yes' : 'No'),
          KVRow('Allow tools', _bool(d['allow_tools']) ? 'Yes' : 'No'),
          KVRow('Allow MCP', _bool(d['allow_mcp']) ? 'Yes' : 'No'),
          if (d['error'] != null) KVRow('Error', _str(d['error'])),
          if (d['block_reason'] != null) KVRow('Blocked', _str(d['block_reason'])),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: canStart ? () => _remoteAction('start') : null,
                icon: const Icon(Icons.play_arrow_rounded, size: 16),
                label: const Text('Start'),
              ),
              OutlinedButton.icon(
                onPressed: canStop ? () => _remoteAction('stop') : null,
                icon: const Icon(Icons.stop_rounded, size: 16),
                label: const Text('Stop'),
              ),
              OutlinedButton.icon(
                onPressed: () => _remoteAction('restart'),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Restart'),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto-start on launch', style: TextStyle(fontSize: 13)),
            value: _bool(d['auto_start']),
            onChanged: (v) async {
              if (v && !await _confirmEnable('remote')) return;
              await _putAndRefresh(
                'remote',
                (a) => a.remoteAccess(),
                (a) => a.put('/api/settings/remote-access/auto-start', {'enabled': v}),
                v ? 'Remote auto-start enabled' : 'Remote auto-start disabled',
              );
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Allow tools over remote access', style: TextStyle(fontSize: 13)),
            value: _bool(d['allow_tools']),
            onChanged: (v) => _remoteAllow(tools: v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Allow MCP over remote access', style: TextStyle(fontSize: 13)),
            value: _bool(d['allow_mcp']),
            onChanged: (v) => _remoteAllow(mcp: v),
          ),
        ],
      ),
    );
  }

  Future<void> _remoteAction(String action) async {
    if (action == 'start' && !await _confirmEnable('remote')) return;
    final api = _api;
    if (api == null) return;
    try {
      await api.post('/api/settings/remote-access/$action');
      await _refresh('remote', (a) => a.remoteAccess());
      if (mounted) toast(context, 'Remote access $action requested');
    } on StudioApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Remote $action failed: $e');
    }
  }

  Future<void> _remoteAllow({bool? tools, bool? mcp}) async {
    final d = _data['remote'];
    if (d == null) return;
    await _putAndRefresh(
      'remote',
      (a) => a.remoteAccess(),
      (a) => a.put('/api/settings/remote-access/allow', {
        'tools': tools ?? _bool(d['allow_tools']),
        'mcp': mcp ?? _bool(d['allow_mcp']),
      }),
      'Remote access permissions saved',
    );
  }

  // --- Backup ----------------------------------------------------------------

  Widget _backupSection() {
    if (_unavailable.contains('backup')) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader('Backup'),
          _unavailableCard('Backup settings', Icons.backup_rounded, key: 'backup'),
        ],
      );
    }
    final d = _data['backup'];
    if (d == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader('Backup'),
          _errorCard('backup', _loadAll),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Backup'),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('Automatic backup', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  StatusPill(
                    label: _bool(d['enabled']) ? 'Enabled' : 'Disabled',
                    color: _bool(d['enabled']) ? StudioColors.success : StudioColors.warning,
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _editBackup,
                    icon: const Icon(Icons.edit_rounded, size: 16),
                    label: const Text('Edit'),
                  ),
                ],
              ),
              KVRow('Interval', '${_int(d['interval_hours']) ?? '—'} hours'),
              KVRow('Keep', '${_int(d['keep']) ?? '—'} backups'),
              KVRow('Folder', _str(d['folder'])),
              KVRow('Default folder', _str(d['default_folder'])),
              KVRow('Include media', _bool(d['include_media']) ? 'Yes' : 'No'),
              if (d['last_backup_at'] != null) KVRow('Last backup', _str(d['last_backup_at'])),
              if (d['next_backup_at'] != null) KVRow('Next backup', _str(d['next_backup_at'])),
              if (d['last_error'] != null) KVRow('Last error', _str(d['last_error'])),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editBackup() async {
    final d = _data['backup'];
    if (d == null) return;
    var enabled = _bool(d['enabled']);
    var includeMedia = _bool(d['include_media']);
    final intervalCtrl = TextEditingController(text: '${_int(d['interval_hours']) ?? 24}');
    final keepCtrl = TextEditingController(text: '${_int(d['keep']) ?? 7}');
    final folderCtrl = TextEditingController(text: _str(d['folder'], ''));
    String? error;
    final payload = await showStudioSheet<Map<String, dynamic>>( scroll: true,
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Backup settings', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enabled'),
                value: enabled,
                onChanged: (v) => setSheetState(() => enabled = v),
              ),
              TextField(
                controller: intervalCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Interval (hours)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: keepCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Keep (number of backups)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: folderCtrl,
                decoration: const InputDecoration(labelText: 'Folder (leave empty for default)'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include media'),
                value: includeMedia,
                onChanged: (v) => setSheetState(() => includeMedia = v),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(error!, style: const TextStyle(color: StudioColors.danger, fontSize: 12.5)),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  const Spacer(),
                  FilledButton(
                    onPressed: () {
                      final interval = int.tryParse(intervalCtrl.text.trim());
                      final keep = int.tryParse(keepCtrl.text.trim());
                      if (interval == null || interval < 1 || keep == null || keep < 1) {
                        setSheetState(() => error = 'Interval and keep must be positive integers.');
                        return;
                      }
                      final folder = folderCtrl.text.trim();
                      Navigator.pop(ctx, {
                        'enabled': enabled,
                        'interval_hours': interval,
                        'keep': keep,
                        'folder': folder.isEmpty ? null : folder,
                        'include_media': includeMedia,
                      });
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    intervalCtrl.dispose();
    keepCtrl.dispose();
    folderCtrl.dispose();
    if (payload == null || !mounted) return;
    await _putAndRefresh(
      'backup',
      (a) => a.backupSettings(),
      (a) => a.put('/api/backup/settings', payload),
      'Backup settings saved',
    );
  }
}
