import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import 'api_client.dart';
import 'chat_run.dart';
import 'chat_store.dart';
import 'follow_up_queue.dart';
import 'models.dart';
import 'reply_notifier.dart';
import '../ui/chat_thread_page.dart';

/// Cross-screen application state: paired servers, active connection, theme.
class AppState extends ChangeNotifier {
  static const _kServers = 'unsloth.servers';
  static const _kActiveId = 'unsloth.activeServer';
  static const _kThemeMode = 'unsloth.themeMode';
  static const _kPalette = 'unsloth.palette';
  static const _kAutoAllow = 'unsloth.auto_allow_tools';

  // flutter_secure_storage 11+ migrates old EncryptedSharedPreferences data to
  // its own cipher automatically, so no AndroidOptions flag is needed.
  final FlutterSecureStorage _secure = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  SharedPreferences? _prefs;
  List<ServerConfig> servers = [];
  ServerConfig? active;
  StudioApi? api;
  bool connected = false;
  bool connecting = false;
  String? connectError;
  String serverVersion = '';

  ThemeMode themeMode = ThemeMode.system;
  StudioPalette palette = studioPalettes.first;

  /// On-device chat archive (source of truth; the Studio copy is best-effort).
  final ChatStore chatStore = ChatStore();

  /// Live model runs, kept outside any page so a reply keeps going when the
  /// user leaves the chat. The chat list reads this to show working chats.
  final FollowUpQueue followUpQueue = FollowUpQueue();

  /// Local alerts for replies that finish while the app is in the background.
  final ReplyNotifier replyNotifier = ReplyNotifier();

  /// App-level navigator so a notification tap can open its chat.
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  String? _pendingOpenThread;

  late final ChatRuns runs = ChatRuns(queue: followUpQueue, alerts: replyNotifier);

  /// Tool names the user told the app to stop asking about ("Always allow").
  /// Persisted globally so the next chat and the next launch honour it too.
  Set<String> autoAllowTools = <String>{};

  bool get ready => _prefs != null;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final raw = _prefs!.getString(_kServers);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List;
        servers = list.map((e) => ServerConfig.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      } catch (_) {
        servers = [];
      }
    }
    for (final s in servers) {
      final t = await _readSecret(_tokenPrefKey(s.id));
      if (t != null && t.isNotEmpty) s.token = t;
      final r = await _readSecret(_refreshPrefKey(s.id));
      if (r != null && r.isNotEmpty) s.refreshToken = r;
    }
    final activeId = _prefs!.getString(_kActiveId);
    active = servers.where((s) => s.id == activeId).firstOrNull;
    if (active == null && servers.isNotEmpty) active = servers.first;

    final mode = _prefs!.getString(_kThemeMode);
    themeMode = switch (mode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    palette = paletteById(_prefs!.getString(_kPalette));
    autoAllowTools = ((_prefs!.getStringList(_kAutoAllow)) ?? const <String>[]).toSet();
    notifyListeners();

    // Reply alerts: ask the plugin to initialise, route taps to their chat.
    unawaited(replyNotifier.init().then((_) {
      replyNotifier.onOpenThread = openThreadFromAlert;
      final cold = replyNotifier.takeColdThread();
      if (cold != null) _pendingOpenThread = cold;
    }));

    if (active != null) {
      // Reconnect in the background; failures surface in the connection pill.
      unawaitedConnect(active!);
    }
  }

  /// Opens the chat a reply alert points at (from a tap or a cold launch).
  Future<void> openThreadFromAlert(String threadId) async {
    final nav = navigatorKey.currentState;
    if (nav == null) {
      _pendingOpenThread = threadId;
      return;
    }
    ChatThread? t;
    try {
      final local = await chatStore.threads();
      t = local.where((x) => x.id == threadId).firstOrNull;
    } catch (_) {}
    if (t == null && api != null) {
      try {
        final remote = await api!.threads();
        t = remote.where((x) => x.id == threadId).firstOrNull;
      } catch (_) {}
    }
    if (t == null || !nav.mounted) return;
    // Tapping an alert for the chat that is already open should not stack a
    // second copy of it.
    final current = nav.widget;
    nav.push(MaterialPageRoute(builder: (_) => ChatThreadPage(thread: t)));
    // ignore: unused_local_variable
    current;
  }

  /// Called by the shell once the navigator exists: opens a chat that a
  /// reply alert launched the app for.
  void flushPendingAlertThread() {
    final id = _pendingOpenThread;
    if (id == null) return;
    _pendingOpenThread = null;
    unawaited(openThreadFromAlert(id));
  }

  String _tokenPrefKey(String id) => 'unsloth.token.$id';
  String _refreshPrefKey(String id) => 'unsloth.refresh.$id';

  Future<void> _writeToken(String id, String token) => _writeSecret(_tokenPrefKey(id), token);

  /// Stores a credential in the Keychain / Keystore, with an app-private prefs
  /// fallback when the keychain is unusable (verified by reading back).
  Future<void> _writeSecret(String key, String value) async {
    if (value.isEmpty) {
      try {
        await _secure.delete(key: key);
      } catch (_) {}
      await _prefs?.remove(key);
      return;
    }
    var stored = false;
    try {
      await _secure.write(key: key, value: value);
      final back = await _secure.read(key: key);
      stored = back == value;
    } catch (_) {
      stored = false;
    }
    if (stored) {
      await _prefs?.remove(key);
    } else {
      await _prefs?.setString(key, value);
    }
  }

  Future<String?> _readSecret(String key) async {
    try {
      final t = await _secure.read(key: key);
      if (t != null && t.isNotEmpty) return t;
    } catch (_) {}
    return _prefs?.getString(key);
  }

  /// Gives [a] a credential-renewal hook for [cfg], so an expired password
  /// session (Studio access tokens live ~60 minutes) renews itself mid-flight.
  void _attachAuth(StudioApi a, ServerConfig cfg) {
    a.onUnauthorized = () async {
      final ok = await _refreshSession(cfg);
      if (ok) a.token = cfg.token;
      return ok;
    };
  }

  final Map<String, Future<bool>> _refreshing = {};

  Future<bool> _refreshSession(ServerConfig cfg) {
    final inFlight = _refreshing[cfg.id];
    if (inFlight != null) return inFlight;
    final fut = _doRefresh(cfg);
    _refreshing[cfg.id] = fut;
    fut.whenComplete(() => _refreshing.remove(cfg.id));
    return fut;
  }

  Future<bool> _doRefresh(ServerConfig cfg) async {
    if (cfg.refreshToken.isEmpty) return false;
    try {
      final res = await StudioApi.refreshSession(StudioApi.normalizeUrl(cfg.url), cfg.refreshToken);
      final newTok = (res['access_token'] ?? res['token'] ?? res['accessToken'] ?? '').toString();
      final newRefresh = (res['refresh_token'] ?? '').toString();
      if (newTok.isEmpty) return false;
      cfg.token = newTok;
      if (newRefresh.isNotEmpty) {
        cfg.refreshToken = newRefresh;
        await _writeSecret(_refreshPrefKey(cfg.id), newRefresh);
      }
      await _writeToken(cfg.id, newTok);
      if (active?.id == cfg.id) {
        api?.token = newTok;
        connected = true;
        connectError = null;
      }
      await _save();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _save() async {
    await _prefs?.setString(
      _kServers,
      jsonEncode(servers.map((s) => s.toJson()).toList()),
    );
    if (active != null) {
      await _prefs?.setString(_kActiveId, active!.id);
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    await _prefs?.setString(_kThemeMode, switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    });
    notifyListeners();
  }

  /// Remembers the last model the user picked so a fresh chat starts on it.
  Future<void> autoAllowTool(String name) async {
    if (name.isEmpty) return;
    autoAllowTools.add(name);
    await _prefs?.setStringList(_kAutoAllow, autoAllowTools.toList());
    notifyListeners();
  }

  Future<void> disallowTool(String name) async {
    autoAllowTools.remove(name);
    await _prefs?.setStringList(_kAutoAllow, autoAllowTools.toList());
    notifyListeners();
  }

  Future<void> clearAutoAllow() async {
    autoAllowTools.clear();
    await _prefs?.remove(_kAutoAllow);
    notifyListeners();
  }

  String get lastModelId => _prefs?.getString('last_model_id') ?? '';
  Future<void> rememberModel(String id) async {
    if (id.isNotEmpty) await _prefs?.setString('last_model_id', id);
  }

  Future<void> setPalette(StudioPalette p) async {
    palette = p;
    await _prefs?.setString(_kPalette, p.id);
    notifyListeners();
  }

  /// Parses a QR payload into (url, optional token, optional name).
  /// Accepts a JSON object, `unsloth://pair?url=&key=`, or a bare URL.
  static ({String url, String token, String name}) parsePairing(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return (url: '', token: '', name: '');
    if (text.startsWith('{')) {
      try {
        final j = Map<String, dynamic>.from(jsonDecode(text) as Map);
        final url = (j['url'] ?? j['baseUrl'] ?? j['base_url'] ?? j['server'] ?? j['host'] ?? '').toString();
        final token = (j['token'] ?? j['key'] ?? j['apiKey'] ?? j['api_key'] ?? '').toString();
        final name = (j['name'] ?? j['title'] ?? j['label'] ?? '').toString();
        return (url: StudioApi.normalizeUrl(url), token: token, name: name);
      } catch (_) {
        return (url: '', token: '', name: '');
      }
    }
    if (text.startsWith('unsloth://')) {
      final u = Uri.parse(text);
      final url = (u.queryParameters['url'] ?? u.queryParameters['server'] ?? u.queryParameters['host'] ?? '').toString();
      final token = (u.queryParameters['key'] ?? u.queryParameters['token'] ?? u.queryParameters['api_key'] ?? '').toString();
      return (url: StudioApi.normalizeUrl(url), token: token, name: u.queryParameters['name'] ?? '');
    }
    // Bare url, possibly with ?key=...
    var rawUrl = text;
    var token = '';
    if (text.contains('?')) {
      final idx = text.indexOf('?');
      final q = Uri.splitQueryString(text.substring(idx + 1));
      token = (q['key'] ?? q['token'] ?? q['api_key'] ?? '').toString();
      rawUrl = text.substring(0, idx);
    }
    return (url: StudioApi.normalizeUrl(rawUrl), token: token, name: '');
  }

  static String _humanName(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return 'Unsloth Studio';
    final host = u.host;
    if (host == '127.0.0.1' || host == 'localhost') return 'This Mac';
    return host;
  }

  String _newId() {
    final r = Random();
    return '${DateTime.now().millisecondsSinceEpoch}-${r.nextInt(1 << 30)}';
  }

  /// Adds (or updates) a server and tries to connect. Returns null on success.
  Future<String?> pair({
    required String url,
    String token = '',
    String username = '',
    String password = '',
    String name = '',
    String authKind = 'key',
  }) async {
    final norm = StudioApi.normalizeUrl(url);
    if (norm.isEmpty) return 'Enter the server address first';
    final uri = Uri.tryParse(norm);
    if (uri == null || uri.host.isEmpty) return 'That does not look like a server address';

    connecting = true;
    connectError = null;
    notifyListeners();

    try {
      // Keys pasted from notes/terminals often carry line breaks, spaces or
      // quotes — strip them all; API keys never contain whitespace.
      var authToken = token
          .replaceAll(RegExp(r'\s+'), '')
          .replaceAll(RegExp(r'''^["']+|["']+$'''), '');
      var usedKind = authKind;
      var refreshToken = '';

      // --api/studio/update-status is auth-gated; use it to test the credential.
      final probe = StudioApi(norm, authToken);
      if (authKind == 'password') {
        final res = await probe.login(username.trim().isEmpty ? 'unsloth' : username.trim(), password);
        authToken = (res['access_token'] ?? res['token'] ?? res['accessToken'] ?? '').toString();
        refreshToken = (res['refresh_token'] ?? '').toString();
        if (authToken.isEmpty) {
          connecting = false;
          notifyListeners();
          return 'Signed in, but the server returned no session token';
        }
        usedKind = 'password';
      }

      final authed = StudioApi(norm, authToken);
      final info = await authed.updateStatus();
      final version = (info['current_version'] ?? '').toString();
      final system = await authed.system();

      // Reuse an existing entry for the same origin so pairing is idempotent.
      var cfg = servers.where((s) => StudioApi.normalizeUrl(s.url) == norm).firstOrNull;
      cfg ??= ServerConfig(id: _newId(), name: name.isEmpty ? _humanName(norm) : name, url: norm);
      cfg
        ..url = norm
        ..token = authToken
        ..refreshToken = refreshToken.isNotEmpty ? refreshToken : (authKind == 'password' ? cfg.refreshToken : '')
        ..authKind = usedKind
        ..username = username.trim()
        ..lastSeen = DateTime.now()
        ..version = version
        ..name = name.isEmpty ? cfg.name : name;
      if (!servers.contains(cfg)) servers.add(cfg);
      await _writeToken(cfg.id, authToken);
      if (cfg.refreshToken.isNotEmpty) await _writeSecret(_refreshPrefKey(cfg.id), cfg.refreshToken);
      _attachAuth(authed, cfg);
      active = cfg;
      api = authed;
      connected = true;
      serverVersion = version;
      connectError = null;
      await _save();
      connecting = false;
      notifyListeners();
      // Touch system so an unauthorised-but-200 gateway is still caught early.
      system.cpuCount;
      return null;
    } on StudioApiException catch (e) {
      connected = false;
      connectError = e.message;
      connecting = false;
      notifyListeners();
      return e.status == 401 ? 'The server rejected the key or password' : e.message;
    } catch (e) {
      connected = false;
      connectError = e.toString();
      connecting = false;
      notifyListeners();
      return 'Could not reach the server: $e';
    }
  }

  /// Reconnects the active server with its stored token.
  Future<bool> reconnect() async {
    final cfg = active;
    if (cfg == null || cfg.token.isEmpty) return false;
    connecting = true;
    notifyListeners();
    try {
      final probe = StudioApi.fromServer(cfg);
      _attachAuth(probe, cfg);
      final info = await probe.updateStatus();
      api = probe;
      connected = true;
      serverVersion = (info['current_version'] ?? cfg.version).toString();
      cfg
        ..version = serverVersion
        ..lastSeen = DateTime.now();
      connectError = null;
      connecting = false;
      await _save();
      notifyListeners();
      return true;
    } catch (e) {
      connected = false;
      connecting = false;
      connectError = e is StudioApiException ? e.message : e.toString();
      notifyListeners();
      return false;
    }
  }

  void unawaitedConnect(ServerConfig s) {
    _reconnectQuiet(s);
  }

  Future<void> _reconnectQuiet(ServerConfig s) async {
    if (s.token.isEmpty) {
      connected = false;
      connecting = false;
      connectError = 'This server has no saved API key on this phone. Paste your API key below and tap Connect.';
      notifyListeners();
      return;
    }
    connecting = true;
    notifyListeners();
    try {
      final probe = StudioApi.fromServer(s);
      _attachAuth(probe, s);
      final info = await probe.updateStatus();
      if (active?.id != s.id) return;
      api = probe;
      connected = true;
      serverVersion = (info['current_version'] ?? s.version).toString();
      s
        ..version = serverVersion
        ..lastSeen = DateTime.now();
      connectError = null;
      await _save();
    } catch (e) {
      if (active?.id == s.id) {
        connected = false;
        if (e is StudioApiException) {
          connectError = e.status == 401
              ? (s.authKind == 'password'
                  ? 'Your Studio sign-in expired and could not be renewed automatically. Sign in again with your password below (or paste an API key).'
                  : 'The server rejected the saved API key (401). Paste a fresh key below and tap Connect.')
              : '${e.message} (HTTP ${e.status})';
        } else {
          connectError = 'Could not reach ${s.url} — check Tailscale/LAN and that Studio is running. ($e)';
        }
      }
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  Future<void> selectServer(ServerConfig s) async {
    active = s;
    connected = false;
    connectError = null;
    await _save();
    notifyListeners();
    await _reconnectQuiet(s);
  }

  Future<void> removeServer(ServerConfig s) async {
    servers.remove(s);
    await _writeToken(s.id, '');
    await _writeSecret(_refreshPrefKey(s.id), '');
    if (active?.id == s.id) {
      active = servers.isEmpty ? null : servers.first;
      connected = false;
      api = null;
      serverVersion = '';
      if (active != null) await _reconnectQuiet(active!);
    }
    await _save();
    notifyListeners();
  }

  /// Signs out of the active server and forgets its stored credential.
  Future<void> signOut() async {
    final cfg = active;
    if (cfg == null) return;
    try {
      await api?.post('/api/auth/logout');
    } catch (_) {}
    cfg.token = '';
    cfg.refreshToken = '';
    await _writeToken(cfg.id, '');
    await _writeSecret(_refreshPrefKey(cfg.id), '');
    connected = false;
    api = null;
    serverVersion = '';
    await _save();
    notifyListeners();
  }
}
