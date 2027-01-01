import 'dart:async';
import 'dart:typed_data';
import 'dart:math';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'chat_store.dart';

class StudioApiException implements Exception {
  final String message;
  final int? status;
  /// True when the failure was the network/socket dropping (not the server
  /// answering with an error) — safe for a silent retry.
  final bool transport;

  /// True for an error reported inside the stream (an SSE error payload, e.g.
  /// the model server restarting mid-reply). Safe to retry once when no
  /// answer text has arrived yet, just like a transport drop.
  final bool retryable;
  StudioApiException(this.message, {this.status, this.transport = false, this.retryable = false});
  @override
  String toString() => message;
}

/// Talks to a running Unsloth Studio server. Every call carries the paired
/// API key / session token as a bearer token.
class StudioApi {
  final String baseUrl;
  /// Bearer credential. Mutable because a password session's short-lived
  /// access token is rotated in place by the refresh hook.
  String token;
  final http.Client _client = http.Client();

  /// Called when the server answers 401; returns true when the credential was
  /// renewed (e.g. via Studio's refresh token) and the request should retry.
  Future<bool> Function()? onUnauthorized;

  StudioApi(this.baseUrl, this.token);

  factory StudioApi.fromServer(ServerConfig s) => StudioApi(normalizeUrl(s.url), s.token);

  /// Accepts `host`, `host:port`, `http://host:port/` and normalises to an
  /// origin. Defaults to http + port 8888, Studio's default.
  static String normalizeUrl(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    if (!s.contains('://')) s = 'http://$s';
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) return s;
    final hasPort = uri.hasPort;
    if (!hasPort && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final port = uri.scheme == 'https' ? 443 : 8888;
      return uri.replace(port: port).toString();
    }
    return s;
  }

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final u = Uri.parse('$baseUrl$path');
    if (query == null || query.isEmpty) return u;
    return u.replace(queryParameters: {
      ...u.queryParameters,
      for (final e in query.entries) if (e.value != null) e.key: e.value.toString(),
    });
  }

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  Never _throwFor(http.Response r, String path) {
    String msg = 'HTTP ${r.statusCode}';
    try {
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      if (body is Map) {
        final d = body['detail'] ?? body['message'] ?? body['error'];
        if (d is String) {
          msg = d;
        } else if (d is List && d.isNotEmpty && d.first is Map) {
          msg = (d.first['msg'] ?? d.first.toString()).toString();
        } else if (d != null) {
          msg = d.toString();
        }
      }
    } catch (_) {
      if (r.body.isNotEmpty && r.body.length < 200) msg = r.body;
    }
    throw StudioApiException(msg, status: r.statusCode);
  }

  dynamic _decode(http.Response r, String path) {
    if (r.statusCode >= 400) _throwFor(r, path);
    if (r.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  /// Runs one HTTP call; on 401 asks [onUnauthorized] to renew the credential
  /// and retries exactly once.
  Future<http.Response> _send(Future<http.Response> Function() run) async {
    var r = await run();
    if (r.statusCode == 401 && onUnauthorized != null) {
      final renewed = await onUnauthorized!();
      if (renewed) r = await run();
    }
    return r;
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    try {
      final r = await _send(() => _client.get(_uri(path, query), headers: _headers).timeout(const Duration(seconds: 40)));
      return _decode(r, path);
    } on SocketException catch (e) {
      throw StudioApiException('Cannot reach the server (${e.message})');
    } on TimeoutException {
      throw StudioApiException('The server took too long to answer');
    } on http.ClientException catch (e) {
      throw StudioApiException('Connection failed: ${e.message}');
    }
  }

  Future<dynamic> post(String path, [Map<String, dynamic>? body, Duration? timeout]) async {
    try {
      final r = await _send(() => _client
          .post(_uri(path), headers: _headers, body: jsonEncode(body ?? const {}))
          .timeout(timeout ?? const Duration(seconds: 90)));
      return _decode(r, path);
    } on SocketException catch (e) {
      throw StudioApiException('Cannot reach the server (${e.message})');
    } on TimeoutException {
      throw StudioApiException('The server took too long to answer');
    } on http.ClientException catch (e) {
      throw StudioApiException('Connection failed: ${e.message}');
    }
  }

  Future<dynamic> put(String path, [Map<String, dynamic>? body]) async {
    try {
      final r = await _send(() => _client
          .put(_uri(path), headers: _headers, body: jsonEncode(body ?? const {}))
          .timeout(const Duration(seconds: 60)));
      return _decode(r, path);
    } on SocketException catch (e) {
      throw StudioApiException('Cannot reach the server (${e.message})');
    } on TimeoutException {
      throw StudioApiException('The server took too long to answer');
    } on http.ClientException catch (e) {
      throw StudioApiException('Connection failed: ${e.message}');
    }
  }

  Future<dynamic> patch(String path, [Map<String, dynamic>? body]) async {
    try {
      final r = await _send(() => _client
          .patch(_uri(path), headers: _headers, body: jsonEncode(body ?? const {}))
          .timeout(const Duration(seconds: 60)));
      return _decode(r, path);
    } on SocketException catch (e) {
      throw StudioApiException('Cannot reach the server (${e.message})');
    } on TimeoutException {
      throw StudioApiException('The server took too long to answer');
    } on http.ClientException catch (e) {
      throw StudioApiException('Connection failed: ${e.message}');
    }
  }

  Future<dynamic> delete(String path, [Map<String, dynamic>? query]) async {
    try {
      final r = await _send(() => _client.delete(_uri(path, query), headers: _headers).timeout(const Duration(seconds: 60)));
      return _decode(r, path);
    } on SocketException catch (e) {
      throw StudioApiException('Cannot reach the server (${e.message})');
    } on TimeoutException {
      throw StudioApiException('The server took too long to answer');
    } on http.ClientException catch (e) {
      throw StudioApiException('Connection failed: ${e.message}');
    }
  }

  // ---------------------------------------------------------------------------
  // Auth / identity
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> authStatus() async {
    final j = await get('/api/auth/status');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  /// Exchanges a Studio refresh token for a fresh access+refresh pair.
  /// Single-use on the server: the returned refresh token replaces the old one.
  static Future<Map<String, dynamic>> refreshSession(String baseUrl, String refreshToken) async {
    final c = http.Client();
    try {
      final r = await c
          .post(Uri.parse('$baseUrl/api/auth/refresh'),
              headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
              body: jsonEncode({'refresh_token': refreshToken}))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode >= 400) {
        throw StudioApiException('Session refresh failed (HTTP ${r.statusCode})', status: r.statusCode);
      }
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
    } finally {
      c.close();
    }
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    final j = await post('/api/auth/login', {'username': username, 'password': password});
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<Map<String, dynamic>> account() async {
    final j = await get('/api/auth/account');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<Map<String, dynamic>> updateStatus() async {
    final j = await get('/api/studio/update-status');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  // ---------------------------------------------------------------------------
  // Models
  // ---------------------------------------------------------------------------

  Future<List<ModelInfo>> models() async {
    // /v1/models is the set of models the server can actually load right now
    // (quant, context length, loaded flag). /api/models/list carries the rich
    // flags (vision, audio, gguf, mlx) for a larger catalogue — use it to
    // enrich entries we know about.
    final runtime = <String, Map<String, dynamic>>{};
    final v1 = await get('/v1/models');
    if (v1 is Map && v1['data'] is List) {
      for (final m in v1['data'] as List) {
        if (m is Map && m['id'] != null) runtime[m['id'].toString()] = Map<String, dynamic>.from(m);
      }
    }
    final meta = <String, Map<String, dynamic>>{};
    try {
      final listJ = await get('/api/models/list');
      if (listJ is Map && listJ['models'] is List) {
        for (final m in listJ['models'] as List) {
          if (m is Map && m['id'] != null) meta[m['id'].toString()] = Map<String, dynamic>.from(m);
        }
      }
    } catch (_) {}
    final out = <ModelInfo>[];
    final seen = <String>{};
    for (final entry in runtime.entries) {
      final combined = <String, dynamic>{...?meta[entry.key], ...entry.value};
      // Prefer the friendly catalogue name, keep v1 capabilities.
      if (meta[entry.key]?['name'] != null) combined['name'] = meta[entry.key]!['name'];
      combined['capabilities'] = entry.value['capabilities'] ?? meta[entry.key]?['capabilities'];
      out.add(ModelInfo.fromJson(combined));
      seen.add(entry.key);
    }
    // Anything in the catalogue that is not in /v1/models: skip — those are not
    // installed locally (they show up on the Discover tab instead).
    seen.length;
    out.sort((a, b) {
      if (a.loaded != b.loaded) return a.loaded ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  /// Saved external providers configured in Studio, each with the model ids it
  /// serves (the Custom provider points at e.g. a local LM Studio server).
  Future<List<StudioProvider>> providers() async {
    final j = await get('/api/providers/');
    final out = <StudioProvider>[];
    if (j is List) {
      for (final p in j) {
        if (p is Map) out.add(StudioProvider.fromJson(Map<String, dynamic>.from(p)));
      }
    } else if (j is Map && j['providers'] is List) {
      for (final p in j['providers'] as List) {
        if (p is Map) out.add(StudioProvider.fromJson(Map<String, dynamic>.from(p)));
      }
    }
    out.sort((a, b) {
      if (a.isEnabled != b.isEnabled) return a.isEnabled ? -1 : 1;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return out;
  }

  Future<List<HubModel>> localModels() async {
    final j = await get('/api/hub/unsloth-models');
    final out = <HubModel>[];
    if (j is Map && j['models'] is List) {
      for (final m in j['models'] as List) {
        if (m is Map) out.add(HubModel.fromJson(Map<String, dynamic>.from(m)));
      }
    }
    return out;
  }

  Future<void> loadModel(String modelId, {String? variant}) async {
    await post('/api/inference/load', {
      'model_path': modelId,
      if (variant != null && variant.isNotEmpty) 'gguf_variant': variant,
      'use_saved_settings': true,
    }, const Duration(seconds: 120));
  }

  Future<void> unloadModel(String modelId) async {
    await post('/api/inference/unload', {'model_path': modelId});
  }

  Future<Map<String, dynamic>> loadProgress() async {
    final j = await get('/api/inference/load-progress');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<dynamic> searchHubModels(String query) async {
    // /api/hub/proxy proxies Hugging Face model search.
    return get('/api/hub/proxy/api/models', query: {
      'search': query,
      'limit': 20,
      'sort': 'downloads',
      'direction': '-1',
    });
  }

  Future<List<String>> ggufVariants(String repoId) async {
    final j = await get('/api/hub/gguf-variants', query: {'repo_id': repoId});
    final out = <String>[];
    if (j is Map) {
      final v = j['variants'] ?? j['files'] ?? j['data'];
      if (v is List) {
        for (final item in v) {
          if (item is String) out.add(item);
          if (item is Map) {
            final label = item['label'] ?? item['quant'] ?? item['name'] ?? item['id'];
            if (label != null) out.add(label.toString());
          }
        }
      }
    }
    return out;
  }

  Future<void> downloadModel(String repoId, {String? variant}) async {
    await post('/api/hub/download', {
      'repo_id': repoId,
      'gguf_variant': ?variant,
    });
  }

  Future<List<Map<String, dynamic>>> activeDownloads() async {
    final j = await get('/api/hub/active-downloads');
    final out = <Map<String, dynamic>>[];
    if (j is Map) {
      for (final key in ['downloads', 'active_downloads', 'items', 'active']) {
        if (j[key] is List) {
          for (final d in j[key] as List) {
            if (d is Map) out.add(Map<String, dynamic>.from(d));
          }
        }
      }
      if (out.isEmpty && j.values.any((v) => v is Map)) {
        for (final v in j.values) {
          if (v is Map) out.add(Map<String, dynamic>.from(v));
        }
      }
    }
    return out;
  }

  Future<void> cancelDownload(String repoId) async {
    await post('/api/hub/download/cancel', {'repo_id': repoId});
  }

  // ---------------------------------------------------------------------------
  // Chat
  // ---------------------------------------------------------------------------

  Future<List<ChatThread>> threads() async {
    final j = await get('/api/chat/threads');
    final out = <ChatThread>[];
    if (j is Map && j['threads'] is List) {
      for (final t in j['threads'] as List) {
        if (t is Map) out.add(ChatThread.fromJson(Map<String, dynamic>.from(t)));
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<void> saveThread(ChatThread t) async {
    await post('/api/chat/threads', {
      'id': t.id,
      'title': t.title,
      'modelType': t.modelType,
      'modelId': t.modelId,
      'archived': t.archived,
      'createdAt': t.createdAt == 0 ? DateTime.now().millisecondsSinceEpoch : t.createdAt,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> renameThread(String id, String title) async {
    await patch('/api/chat/threads/$id', {'title': title});
  }

  /// Points an existing thread at a different model (local id or `external::…`).
  Future<void> updateThreadModel(String id, String modelId) async {
    await patch('/api/chat/threads/$id', {'modelId': modelId, 'modelType': 'base'});
  }

  Future<void> deleteThread(String id) async {
    // Studio deletes threads via DELETE /api/chat/threads with a JSON body.
    final r = await _send(
      () => _client
          .delete(
            _uri('/api/chat/threads'),
            headers: _headers,
            body: jsonEncode({
              'ids': [id],
              'delete_files': false,
              'archived_only': false,
            }),
          )
          .timeout(const Duration(seconds: 60)),
    );
    _decode(r, '/api/chat/threads');
  }

  /// Answer Studio's Allow/Deny prompt for a paused tool call.
  Future<void> confirmToolCall({
    required String approvalId,
    required bool allow,
    String? sessionId,
  }) async {
    await post('/api/inference/tool-confirm', {
      'approval_id': approvalId,
      'decision': allow ? 'allow' : 'deny',
      'session_id': ?sessionId,
    });
  }

  /// Server-side fork of a thread (copies messages into a new thread id).
  /// Returns the new thread id so callers can navigate to the fork.
  Future<String> forkThread(String id, {String? newThreadId}) async {
    final rid = newThreadId ??
        '__LOCALID_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(0xFFFF).toRadixString(36)}';
    final res = await post('/api/chat/threads/$id/fork', {
      'newThreadId': rid,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
    if (res is Map) {
      final got = (res['threadId'] ?? res['id'] ?? (res['thread'] is Map ? (res['thread'] as Map)['id'] : null))?.toString();
      if (got != null && got.isNotEmpty) return got;
    }
    return rid;
  }

  Future<void> setArchived(String id, bool archived) async {
    await patch('/api/chat/threads/$id', {'archived': archived});
  }

  Future<List<ChatMessage>> messages(String threadId) async {
    final j = await get('/api/chat/threads/$threadId/messages');
    final out = <ChatMessage>[];
    final list = (j is Map && j['messages'] is List) ? j['messages'] as List : (j is List ? j : const []);
    for (final m in list) {
      if (m is Map) out.add(ChatMessage.fromJson(Map<String, dynamic>.from(m)));
    }
    out.sort((a, b) {
      final c = a.createdAt.compareTo(b.createdAt);
      if (c != 0) return c;
      // Same millisecond (e.g. saved in one sync): user prompt comes first.
      final r = (a.isUser ? 0 : 1).compareTo(b.isUser ? 0 : 1);
      return r != 0 ? r : a.id.compareTo(b.id);
    });
    return out;
  }

  /// Message counts for many threads in one call (Studio's batch endpoint).
  Future<Map<String, int>> chatMessageCounts(List<String> threadIds) async {
    if (threadIds.isEmpty) return const {};
    final j = await post('/api/chat/messages:counts', {'threadIds': threadIds});
    final m = (j is Map && j['countsByThreadId'] is Map) ? j['countsByThreadId'] as Map : const {};
    return {
      for (final e in m.entries) e.key.toString(): e.value is num ? (e.value as num).toInt() : 0,
    };
  }

  /// Last-message previews for many threads in one call. Studio's batch
  /// endpoint returns the stored messages; we keep only a short one-line
  /// summary per thread so the chat list can show it without opening a chat.
  Future<Map<String, ThreadPreview>> chatThreadPreviews(List<String> threadIds) async {
    if (threadIds.isEmpty) return const {};
    final j = await post('/api/chat/messages:batch', {'threadIds': threadIds, 'view': 'search'});
    final byThread = (j is Map && j['messagesByThreadId'] is Map) ? j['messagesByThreadId'] as Map : const {};
    final out = <String, ThreadPreview>{};
    for (final id in threadIds) {
      final raw = byThread[id];
      if (raw is! List) continue;
      final msgs = <ChatMessage>[];
      for (final m in raw) {
        if (m is Map) {
          try {
            msgs.add(ChatMessage.fromJson(Map<String, dynamic>.from(m)));
          } catch (_) {}
        }
      }
      if (msgs.isEmpty) continue;
      String text = '';
      for (final m in msgs.reversed) {
        final t = previewFromText(m.text);
        if (t.isNotEmpty) {
          text = t;
          break;
        }
        final media = m.mediaParts;
        if (media.isNotEmpty) {
          text = media.length == 1 ? previewLabelForPart(media.first) : '${media.length} attachments';
          break;
        }
      }
      out[id] = ThreadPreview(text, msgs.length);
    }
    return out;
  }

  Future<void> syncMessages(
    String threadId,
    List<ChatMessage> msgs, {
    List<String> deletedIds = const [],
    bool pruneMissing = false,
  }) async {
    await put('/api/chat/threads/$threadId/messages?echoMessages=false', {
      'messages': [for (final m in msgs) if (!m.streaming) m.toSyncJson(threadId)],
      'pruneMissing': pruneMissing,
      'deletedMessageIds': deletedIds,
    });
  }

  /// Streams an OpenAI-style chat completion from Studio's inference API.
  /// Emits events: [('reasoning', text)], [('text', text)], [('done', '')].
  /// [options] are extra Unsloth Studio chat fields merged into the request body:
  /// tool flags (`enable_tools`, `enabled_tools`, `mcp_enabled`, `mcp_server_ids`,
  /// `deep_research_armed`, `permission_mode`, `confirm_tool_calls`), sampling
  /// (`top_k`, `min_p`, `repetition_penalty`, `seed`, `presence_penalty`),
  /// thinking (`enable_thinking`, `reasoning_effort`), `rag_scope`, `thread_id`, etc.
  Stream<MapEntry<String, String>> chatStream({
    required List<Map<String, dynamic>> messages,
    String model = 'default',
    double temperature = 0.6,
    double topP = 0.95,
    int? maxTokens,
    String? systemPrompt,
    bool thinking = true,
    ExternalModel? external,
    Map<String, dynamic>? options,
    String? cancelId,
  }) async* {
    final client = http.Client();
    final payload = <String, dynamic>{
      'model': external?.model ?? model,
      // External provider chat: Studio forwards to the provider's endpoint, so
      // nothing is loaded or downloaded on this host.
      if (external != null) ..._externalFields(external),
      'messages': [
        if (systemPrompt != null && systemPrompt.trim().isNotEmpty)
          {'role': 'system', 'content': systemPrompt.trim()},
        ...messages,
      ],
      'stream': true,
      // Ask Studio for a final usage chunk (completion_tokens) so the app can
      // show a real tok/s figure once a reply finishes.
      'stream_options': {'include_usage': true},
      'temperature': temperature,
      'top_p': topP,
      if (maxTokens != null && maxTokens > 0) 'max_tokens': maxTokens,
      'cancel_id': ?cancelId,
      ...?options,
    };
    http.Request buildRequest() => http.Request('POST', _uri('/api/inference/chat/completions'))
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        // Required by Studio for local tool execution on streaming requests.
        'X-Unsloth-Events': '1',
      })
      ..body = jsonEncode(payload);

    try {
      var resp = await client.send(buildRequest());
      if (resp.statusCode == 400 && external != null && payload['provider_request_usage'] == true) {
        // A strict custom server may reject the usage request: retry without it.
        try {
          await resp.stream.drain<void>();
        } catch (_) {}
        payload.remove('provider_request_usage');
        resp = await client.send(buildRequest());
      }
      if (resp.statusCode == 401 && onUnauthorized != null) {
        try {
          await resp.stream.drain<void>();
        } catch (_) {}
        if (await onUnauthorized!()) {
          resp = await client.send(buildRequest());
        }
      }
      if (resp.statusCode >= 400) {
        final body = await resp.stream.bytesToString();
        String msg = 'HTTP ${resp.statusCode}';
        try {
          final dec = jsonDecode(body);
          if (dec is Map) {
            final err = dec['error'];
            String? m;
            if (err is Map) {
              m = (err['message'] ?? err['detail'])?.toString();
            } else if (err is String) {
              m = err;
            }
            if (m == null || m.trim().isEmpty) {
              final d = dec['detail'];
              if (d is Map) {
                var e = d['error'];
                if (e is Map) e = e['message'] ?? e['detail'] ?? e['type'];
                m = (d['message'] ?? d['msg'] ?? e)?.toString();
              } else if (d != null) {
                m = d.toString();
              }
            }
            m ??= dec['message']?.toString();
            if (m != null && m.trim().isNotEmpty) msg = m.trim();
          }
        } catch (_) {}
        throw StudioApiException(msg, status: resp.statusCode);
      }
      final buffer = StringBuffer();
      await for (final chunk in resp.stream.transform(utf8.decoder)) {
        buffer.write(chunk);
        final text = buffer.toString();
        final lines = text.split('\n');
        buffer.clear();
        buffer.write(lines.removeLast());
        for (final raw in lines) {
          final line = raw.trim();
          if (line.isEmpty || !line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data == '[DONE]') {
            yield const MapEntry('done', '');
            return;
          }
          try {
            final obj = jsonDecode(data);
            if (obj is! Map) continue;
            // Upstreams (LM Studio / llama-server, OpenRouter) can report a
            // mid-stream failure as an SSE error payload instead of a chunk:
            // {"error": {"message": "server is shutting down", ...}}. Studio
            // relays it verbatim. Surface it so the reply fails with the real
            // reason instead of silently ending as an empty "thinking" turn.
            final errObj = obj['error'];
            if (errObj != null) {
              var em = errObj is Map
                  ? (errObj['message'] ?? errObj['detail'] ?? errObj['type'] ?? errObj.toString()).toString()
                  : errObj.toString();
              em = _cleanStreamError(em);
              if (em.isNotEmpty) {
                yield MapEntry('server_error', em);
                continue;
              }
            }
            final choices = obj['choices'];
            final usage = obj['usage'];
            final timings = obj['timings'];
            if (usage is Map || timings is Map) {
              // Studio attaches engine timings (predicted_per_second) to the
              // final chunk; pass both on so the app shows the engine's own
              // speed rather than only a wall-clock estimate.
              final hasTokens = usage is Map && (usage['completion_tokens'] != null || usage['prompt_tokens'] != null);
              if (hasTokens || timings is Map) {
                yield MapEntry('usage', jsonEncode({'usage': usage, 'timings': timings}));
              }
              if (choices is! List || choices.isEmpty) continue;
            }
            if (choices is List && choices.isNotEmpty) {
              final c = choices.first;
              final delta = (c is Map) ? c['delta'] : null;
              if (delta is Map) {
                final rc = delta['reasoning_content'] ?? delta['reasoning'];
                if (rc is String && rc.isNotEmpty) yield MapEntry('reasoning', rc);
                final tc = delta['content'];
                if (tc is String && tc.isNotEmpty) yield MapEntry('text', tc);
                final tcs = delta['tool_calls'];
                if (tcs is List && tcs.isNotEmpty) {
                  yield MapEntry('tool_call', jsonEncode(tcs));
                }
              } else if (c is Map && c['text'] is String) {
                yield MapEntry('text', c['text'] as String);
              }
              if (c is Map && c['finish_reason'] == 'tool_calls') {
                // A tool round finished; the next tokens belong to a new
                // assistant turn after Studio executes the tool(s).
                yield const MapEntry('tool_round_end', '');
              }
            } else if (obj['type'] is String) {
              // Studio's local tool-execution events (X-Unsloth-Events: 1).
              final t = obj['type'] as String;
              if (t == 'tool_status' && obj['content'] is String) {
                yield MapEntry('tool_status', obj['content'] as String);
              } else if (t == 'tool_start') {
                yield MapEntry(
                  'tool_start',
                  jsonEncode({
                    'name': obj['tool_name'] ?? 'tool',
                    'args': (obj['arguments_text'] ?? obj['arguments'] ?? '').toString(),
                    'id': obj['tool_call_id'],
                    'approval_id': obj['approval_id'],
                    'awaiting': obj['awaiting_confirmation'] == true,
                  }),
                );
              } else if (t == 'tool_end') {
                yield MapEntry(
                  'tool_end',
                  jsonEncode({
                    'name': obj['tool_name'] ?? 'tool',
                    'id': obj['tool_call_id'],
                    'result': obj['result']?.toString() ?? '',
                  }),
                );
              } else if (t == 'error' || t == 'tool_error') {
                final msg = (obj['message'] ?? obj['content'] ?? '$obj').toString();
                yield MapEntry('server_error', msg);
              }
            }
          } catch (_) {
            // Partial JSON on a split line — ignore.
          }
        }
      }
      yield const MapEntry('done', '');
    } on StudioApiException {
      rethrow;
    } on SocketException catch (e) {
      throw StudioApiException('Lost the connection to the server (${e.message})', transport: true);
    } catch (e) {
      throw StudioApiException('Generation failed: $e', transport: true);
    } finally {
      client.close();
    }
  }

  /// Stops one in-flight generation (matches the cancel_id sent with it).
  Future<void> cancelGeneration(String cancelId) async {
    await post('/api/inference/cancel', {'cancel_id': cancelId}, const Duration(seconds: 15));
  }

  // ---------------------------------------------------------------------------
  // Training
  // ---------------------------------------------------------------------------

  Future<List<TrainRun>> trainRuns() async {
    final j = await get('/api/train/runs');
    final out = <TrainRun>[];
    if (j is Map && j['runs'] is List) {
      for (final r in j['runs'] as List) {
        if (r is Map) out.add(TrainRun.fromJson(Map<String, dynamic>.from(r)));
      }
    }
    return out;
  }

  Future<TrainStatus> trainStatus() async {
    final j = await get('/api/train/status');
    return TrainStatus.fromJson(j is Map ? Map<String, dynamic>.from(j) : {});
  }

  Future<TrainMetrics> trainMetrics() async {
    final j = await get('/api/train/metrics');
    return TrainMetrics.fromJson(j is Map ? Map<String, dynamic>.from(j) : {});
  }

  Future<void> stopTraining({required bool save, required String jobId}) async {
    await post('/api/train/stop', {'save': save, 'expected_job_id': jobId});
  }

  Future<void> startTraining(Map<String, dynamic> config) async {
    await post('/api/train/start', config);
  }

  Future<List<DatasetItem>> localDatasets() async {
    final j = await get('/api/hub/datasets/local');
    final out = <DatasetItem>[];
    if (j is Map && j['datasets'] is List) {
      for (final d in j['datasets'] as List) {
        if (d is Map) out.add(DatasetItem.fromJson(Map<String, dynamic>.from(d)));
        if (d is String) out.add(DatasetItem(id: d, name: d.split('/').last, source: d, rows: 0));
      }
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

  Future<ExportStatus> exportStatus() async {
    final j = await get('/api/export/status');
    return ExportStatus.fromJson(j is Map ? Map<String, dynamic>.from(j) : {});
  }

  Future<dynamic> exportLogs() async {
    return get('/api/export/logs');
  }

  Future<void> loadCheckpoint(String checkpointPath) async {
    await post('/api/export/load-checkpoint', {'checkpoint_path': checkpointPath});
  }

  // ---------------------------------------------------------------------------
  // System
  // ---------------------------------------------------------------------------

  Future<SystemSnapshot> system() async {
    final j = await get('/api/system');
    return SystemSnapshot.fromJson(j is Map ? Map<String, dynamic>.from(j) : {});
  }

  Future<double> diskFree() async {
    final j = await get('/api/system/disk');
    if (j is Map) {
      final f = j['free_gb'];
      if (f is num) return f.toDouble();
      if (f is String) return double.tryParse(f) ?? 0;
    }
    return 0;
  }

  // ---------------------------------------------------------------------------
  // Settings / keys
  // ---------------------------------------------------------------------------

  Future<List<ApiKeyItem>> apiKeys() async {
    final j = await get('/api/auth/api-keys');
    final out = <ApiKeyItem>[];
    if (j is Map && j['api_keys'] is List) {
      for (final k in j['api_keys'] as List) {
        if (k is Map) out.add(ApiKeyItem.fromJson(Map<String, dynamic>.from(k)));
      }
    }
    return out;
  }

  Future<String> createApiKey(String name) async {
    final j = await post('/api/auth/api-keys', {'name': name, 'access': 'full'});
    if (j is Map) {
      return (j['key'] ?? j['api_key'] ?? j['token'] ?? '').toString();
    }
    return '';
  }

  Future<void> revokeApiKey(int id) async {
    await delete('/api/auth/api-keys/$id');
  }

  Future<Map<String, dynamic>> chatSettings() async {
    final j = await get('/api/chat/settings');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<void> saveChatSettings(Map<String, dynamic> s) async {
    await put('/api/chat/settings', s);
  }

  Future<List<Map<String, dynamic>>> knowledgeBases() async {
    final j = await get('/api/rag/knowledge-bases');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['knowledgeBases'] is List) {
      for (final k in j['knowledgeBases'] as List) {
        if (k is Map) out.add(Map<String, dynamic>.from(k));
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> recipes() async {
    final j = await get('/api/data-recipe/recipes');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['recipes'] is List) {
      for (final k in j['recipes'] as List) {
        if (k is Map) out.add(Map<String, dynamic>.from(k));
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> mcpServers() async {
    final j = await get('/api/mcp/servers/');
    final out = <Map<String, dynamic>>[];
    if (j is Map) {
      for (final key in ['servers', 'items']) {
        if (j[key] is List) {
          for (final k in j[key] as List) {
            if (k is Map) out.add(Map<String, dynamic>.from(k));
          }
        }
      }
    } else if (j is List) {
      for (final k in j) {
        if (k is Map) out.add(Map<String, dynamic>.from(k));
      }
    }
    return out;
  }

  /// Full-text search across saved chats (`POST /api/chat/messages:search`).
  Future<dynamic> searchMessages(List<String> terms, {List<String>? threadIds}) async {
    return post('/api/chat/messages:search', {
      'terms': terms,
      if (threadIds != null && threadIds.isNotEmpty) 'threadIds': threadIds,
    });
  }

  /// All chats/messages in one payload (used for export / copy as Markdown).
  Future<Map<String, dynamic>> chatExport({bool archived = false}) async {
    final j = await get('/api/chat/export', query: {'archived': archived.toString()});
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  /// Surfaces web search settings (max results, blocked sites, whether the
  /// server allows editing them).
  Future<Map<String, dynamic>> webSearchSettings() async {
    final j = await get('/api/settings/web-search');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  /// Tools exposed by one saved MCP server.
  Future<List<Map<String, dynamic>>> mcpServerTools(String serverId) async {
    final j = await get('/api/mcp/servers/$serverId/tools');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['tools'] is List) {
      for (final t in j['tools'] as List) {
        if (t is Map) out.add(Map<String, dynamic>.from(t));
      }
    } else if (j is List) {
      for (final t in j) {
        if (t is Map) out.add(Map<String, dynamic>.from(t));
      }
    }
    return out;
  }

  /// Ask the server to stop an in-flight generation (`POST /api/inference/cancel`).
  Future<void> cancelInference({String? cancelId}) async {
    await post('/api/inference/cancel', {
      if (cancelId != null && cancelId.isNotEmpty) 'cancel_id': cancelId,
    }, const Duration(seconds: 5));
  }

  // ---------------------------------------------------------------------------
  // Media: images, video, audio
  // ---------------------------------------------------------------------------

  /// Headers for Image.network / video players fetching gallery files.
  Map<String, String> get mediaHeaders => {'Authorization': 'Bearer $token'};

  /// Absolute URL for a relative gallery path (`url` field from gallery items).
  String mediaUrl(String pathOrUrl) {
    if (pathOrUrl.startsWith('http')) return pathOrUrl;
    return '$baseUrl${pathOrUrl.startsWith('/') ? '' : '/'}$pathOrUrl';
  }

  // --- Images ----------------------------------------------------------------

  Future<Map<String, dynamic>> imagesStatus() async {
    final j = await get('/api/inference/images/status');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  /// Starts an image generation. Returns the server's job/status payload.
  Future<Map<String, dynamic>> imageGenerate(Map<String, dynamic> body) async {
    final j = await post('/api/inference/images/generate', body, const Duration(seconds: 45));
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<Map<String, dynamic>> imageProgress() async {
    final j = await get('/api/inference/images/generate-progress');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<void> cancelImageGenerate() async {
    await post('/api/inference/images/generate/cancel', const {}, const Duration(seconds: 10));
  }

  Future<List<Map<String, dynamic>>> imageGallery({int limit = 60}) async {
    final j = await get('/api/inference/images/gallery', query: {'limit': limit});
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['images'] is List) {
      for (final e in j['images'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  Future<void> deleteImage(String id) async {
    await delete('/api/inference/images/gallery/$id');
  }

  /// Raw bytes for a media URL (gallery file, frame, upload). Used to build the
  /// base64 inputs the image/video condition workflows take.
  Future<Uint8List> fetchBytes(String pathOrUrl) async {
    final uri = Uri.parse(mediaUrl(pathOrUrl));
    final r = await _send(() => http.get(uri, headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 180)));
    if (r.statusCode >= 400) {
      throw StudioApiException('Could not fetch media (${r.statusCode})', status: r.statusCode);
    }
    return r.bodyBytes;
  }

  // --- Video -----------------------------------------------------------------

  Future<Map<String, dynamic>> videoStatus() async {
    final j = await get('/api/inference/video/status');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<Map<String, dynamic>> videoGenerate(Map<String, dynamic> body) async {
    final j = await post('/api/inference/video/generate', body, const Duration(seconds: 45));
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<Map<String, dynamic>> videoProgress() async {
    final j = await get('/api/inference/video/generate-progress');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<void> cancelVideoGenerate() async {
    await post('/api/inference/video/generate/cancel', const {}, const Duration(seconds: 10));
  }

  Future<List<Map<String, dynamic>>> videoGallery({int limit = 40}) async {
    final j = await get('/api/inference/video/gallery', query: {'limit': limit});
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['videos'] is List) {
      for (final e in j['videos'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  Future<void> deleteVideo(String id) async {
    await delete('/api/inference/video/gallery/$id');
  }

  /// Cosmos3-Nano Sim-Transfer ("Restyle"): is the restyle model set up and
  /// what is it doing.
  Future<Map<String, dynamic>> videoRestyleStatus() async {
    final j = await get('/api/inference/video/restyle/status');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<Map<String, dynamic>> videoRestyleProgress() async {
    final j = await get('/api/inference/video/restyle/progress');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  /// Starts a restyle: the clip is uploaded as multipart (field `video`) with
  /// the prompt and an optional seed.
  Future<Map<String, dynamic>> videoRestyleStart({
    required List<int> videoBytes,
    required String filename,
    required String prompt,
    int? seed,
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/inference/video/restyle'));
    req.headers.addAll({'Authorization': 'Bearer $token', 'Accept': 'application/json'});
    req.fields['prompt'] = prompt;
    if (seed != null) req.fields['seed'] = '$seed';
    req.files.add(http.MultipartFile.fromBytes('video', videoBytes, filename: filename));
    final streamed = await req.send().timeout(const Duration(minutes: 5));
    final r = await http.Response.fromStream(streamed);
    final j = _decode(r, '/api/inference/video/restyle');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<void> cancelVideoRestyle() async {
    try {
      await post('/api/inference/video/restyle/cancel', const {}, const Duration(seconds: 10));
    } catch (_) {}
  }

  // --- Audio -----------------------------------------------------------------

  Future<Map<String, dynamic>> audioCatalog() async {
    final j = await get('/api/inference/audio/catalog');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<List<String>> audioFormats() async {
    final j = await get('/api/inference/audio/formats');
    if (j is Map && j['formats'] is List) {
      return (j['formats'] as List).map((e) => '$e').toList();
    }
    return const ['wav', 'mp3', 'flac', 'opus', 'aac'];
  }

  Future<Map<String, dynamic>> audioSttStatus() async {
    final j = await get('/api/inference/audio/stt/status');
    return j is Map ? Map<String, dynamic>.from(j) : {};
  }

  Future<List<Map<String, dynamic>>> audioVoices() async {
    final j = await get('/api/inference/audio/voices');
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['voices'] is List) {
      for (final e in j['voices'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  /// Text to speech. Returns either JSON (with a file url) or raw audio bytes.
  Future<dynamic> audioSpeech(Map<String, dynamic> body) async {
    final r = await _client
        .post(_uri('/api/inference/audio/speech'), headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 180));
    if (r.statusCode >= 400) _throwFor(r, '/api/inference/audio/speech');
    final ct = (r.headers['content-type'] ?? '').toLowerCase();
    if (ct.contains('application/json')) {
      final t = utf8.decode(r.bodyBytes);
      return t.isEmpty ? {} : jsonDecode(t);
    }
    if (r.bodyBytes.isEmpty) return <String, dynamic>{};
    return r.bodyBytes;
  }

  /// Transcribe audio from a base64/data source (`TranscribeRequest.audio`).
  Future<Map<String, dynamic>> audioTranscribe(Map<String, dynamic> body) async {
    final j = await post('/api/inference/audio/transcribe', body, const Duration(seconds: 300));
    return j is Map ? Map<String, dynamic>.from(j) : {'text': '$j'};
  }

  Future<List<Map<String, dynamic>>> audioGallery({int limit = 40, bool archived = false}) async {
    final j = await get('/api/inference/audio/gallery', query: {'limit': limit, 'archived': archived.toString()});
    final out = <Map<String, dynamic>>[];
    if (j is Map && j['clips'] is List) {
      for (final e in j['clips'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    } else if (j is Map && j['items'] is List) {
      for (final e in j['items'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    } else if (j is Map && j['audio'] is List) {
      for (final e in j['audio'] as List) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  Future<void> deleteAudio(String id) async {
    await delete('/api/inference/audio/gallery/$id');
  }

  /// Uploads an audio file for transcription (`POST /api/inference/audio/inputs`).
  /// Returns the created input record (has `id`).
  Future<Map<String, dynamic>> audioUploadInput(Uint8List bytes, String filename) async {
    final req = http.MultipartRequest('POST', _uri('/api/inference/audio/inputs'));
    req.headers.addAll({'Authorization': 'Bearer $token', 'Accept': 'application/json'});
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    final streamed = await req.send().timeout(const Duration(seconds: 180));
    final r = await http.Response.fromStream(streamed);
    final j = _decode(r, '/api/inference/audio/inputs');
    if (j is Map) {
      if (j['input'] is Map) return Map<String, dynamic>.from(j['input']);
      return Map<String, dynamic>.from(j);
    }
    return {};
  }

  /// POST /api/chat/attachment-originals (multipart `file`).
  /// Returns {sha256, sizeBytes} for the stored original, which the message's
  /// attachment record points at (`original: {sha256, sizeBytes}`).
  Future<Map<String, dynamic>> uploadAttachmentOriginal({
    required String name,
    required Uint8List bytes,
    required String mime,
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/chat/attachment-originals'));
    req.headers.addAll({'Authorization': 'Bearer $token', 'Accept': 'application/json'});
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: name));
    final streamed = await req.send().timeout(const Duration(seconds: 120));
    final r = await http.Response.fromStream(streamed);
    final j = _decode(r, '/api/chat/attachment-originals');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// One Audio page run: music, sfx, convert, edit, separate (`POST /audio/run`).
  Future<Map<String, dynamic>> audioRun(Map<String, dynamic> body) async {
    final j = await post('/api/inference/audio/run', body, const Duration(minutes: 20));
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  Future<void> audioCancel(String cancelId) async {
    try {
      await post('/api/inference/audio/cancel', {'cancel_id': cancelId}, const Duration(seconds: 15));
    } catch (_) {}
  }

  Future<void> audioDeleteVoice(String id) async {
    await delete('/api/inference/audio/voices/$id');
  }

  /// Saves a voice from an uploaded input (`POST /audio/voices`).
  Future<Map<String, dynamic>> audioCreateVoice({
    required String name,
    required String inputId,
    String? transcript,
    String? description,
  }) async {
    final j = await post('/api/inference/audio/voices', {
      'source': {'input_id': inputId},
      'name': name,
      if (transcript != null && transcript.trim().isNotEmpty) 'transcript': transcript.trim(),
      if (description != null && description.trim().isNotEmpty) 'description': description.trim(),
    }, const Duration(minutes: 3));
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// Trim / fade / effect / background on a saved clip.
  Future<Map<String, dynamic>> audioProcessClip(String clipId, Map<String, dynamic> body) async {
    final j = await post('/api/inference/audio/gallery/$clipId/process', body, const Duration(minutes: 5));
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// Transcribes a previously uploaded audio input.
  Future<Map<String, dynamic>> audioTranscribeInput(String inputId, {String? model, String? language}) async {
    final j = await post('/api/inference/audio/inputs/$inputId/transcribe', {
      if (model != null && model.isNotEmpty) 'model': model,
      if (language != null && language.isNotEmpty) 'language': language,
    }, const Duration(seconds: 300));
    return j is Map ? Map<String, dynamic>.from(j) : {'text': '$j'};
  }
}

/// Tidies an error string relayed inside the stream: strips Studio's wrapper
/// text and unwraps a nested JSON `message` (llama-server style) so the UI
/// shows "server is shutting down" rather than a JSON blob.
String _cleanStreamError(String raw) {
  var m = raw.trim();
  const prefix = 'Engine protocol predict stream returned an error:';
  if (m.startsWith(prefix)) m = m.substring(prefix.length).trim();
  try {
    final j = jsonDecode(m);
    if (j is Map) {
      final inner = j['message'] ?? j['detail'];
      if (inner is String && inner.trim().isNotEmpty) m = inner.trim();
    }
  } catch (_) {}
  if (m.length > 300) m = '${m.substring(0, 297)}…';
  return m;
}

Map<String, dynamic> _externalFields(ExternalModel e) {
  final m = <String, dynamic>{
    'provider_id': e.providerId,
    'provider_type': e.providerType,
    'provider_api_type': e.apiType,
    'external_model': e.model,
  };
  if (e.providerBaseUrl.isNotEmpty) m['provider_base_url'] = e.providerBaseUrl;
  // Ask Studio to request token usage from the upstream server (stream_options
  // include_usage). LM Studio and other OpenAI-compatible servers report it;
  // Studio then also attaches engine timings (predicted_per_second), which is
  // the model's real tok/s. A 400 retry below drops it for strict servers.
  m['provider_request_usage'] = true;
  return m;
}
