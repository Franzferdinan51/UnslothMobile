import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import 'api_client.dart';
import 'models.dart';

/// Cross-screen application state: paired servers, active connection, theme.
class AppState extends ChangeNotifier {
  static const _kServers = 'unsloth.servers';
  static const _kActiveId = 'unsloth.activeServer';
  static const _kThemeMode = 'unsloth.themeMode';
  static const _kPalette = 'unsloth.palette';

  final FlutterSecureStorage _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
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
      final t = await _readToken(s.id);
      if (t != null && t.isNotEmpty) s.token = t;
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
    notifyListeners();

    if (active != null) {
      // Reconnect in the background; failures surface in the connection pill.
      unawaitedConnect(active!);
    }
  }

  String _tokenPrefKey(String id) => 'unsloth.token.$id';

  Future<void> _writeToken(String id, String token) async {
    if (token.isEmpty) {
      try {
        await _secure.delete(key: _tokenPrefKey(id));
      } catch (_) {}
      await _prefs?.remove(_tokenPrefKey(id));
      return;
    }
    var stored = false;
    try {
      await _secure.write(key: _tokenPrefKey(id), value: token);
      // Read back: on iOS without the keychain-access-groups entitlement the
      // write "succeeds" but nothing is actually stored. Verify, and fall
      // back to app-private prefs when the keychain is unusable.
      final back = await _secure.read(key: _tokenPrefKey(id));
      stored = back == token;
    } catch (_) {
      stored = false;
    }
    if (stored) {
      await _prefs?.remove(_tokenPrefKey(id));
    } else {
      await _prefs?.setString(_tokenPrefKey(id), token);
    }
  }

  Future<String?> _readToken(String id) async {
    try {
      final t = await _secure.read(key: _tokenPrefKey(id));
      if (t != null && t.isNotEmpty) return t;
    } catch (_) {}
    return _prefs?.getString(_tokenPrefKey(id));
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

      // --api/studio/update-status is auth-gated; use it to test the credential.
      final probe = StudioApi(norm, authToken);
      if (authKind == 'password') {
        final res = await probe.login(username.trim().isEmpty ? 'unsloth' : username.trim(), password);
        authToken = (res['access_token'] ?? res['token'] ?? res['accessToken'] ?? '').toString();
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
        ..authKind = usedKind
        ..username = username.trim()
        ..lastSeen = DateTime.now()
        ..version = version
        ..name = name.isEmpty ? cfg.name : name;
      if (!servers.contains(cfg)) servers.add(cfg);
      await _writeToken(cfg.id, authToken);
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
              ? 'The server rejected the saved API key (401). Paste a fresh key below and tap Connect.'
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
    await _writeToken(cfg.id, '');
    connected = false;
    api = null;
    serverVersion = '';
    await _save();
    notifyListeners();
  }
}
