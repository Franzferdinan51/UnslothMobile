
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/models.dart';

/// Streams some thinking, then throws a retryable mid-stream error like the
/// model engine shutting down. [recoverOnSecond] makes the retry answer.
class FlakyStreamApi extends StudioApi {
  FlakyStreamApi({this.recoverOnSecond = false}) : super('http://127.0.0.1:1', 't');
  final bool recoverOnSecond;
  int calls = 0;

  @override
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
    calls++;
    yield const MapEntry('reasoning', 'thinking about it');
    if (calls == 1 || !recoverOnSecond) {
      throw StudioApiException('server is shutting down', retryable: true);
    }
    yield const MapEntry('text', 'Recovered answer');
  }

  @override
  Future<void> saveThread(ChatThread t) async {}
  @override
  Future<void> syncMessages(String threadId, List<ChatMessage> msgs,
      {List<String> deletedIds = const [], bool pruneMissing = false}) async {}
  @override
  Future<List<ModelInfo>> models() async => const [];
  @override
  Future<List<StudioProvider>> providers() async => const [];
  @override
  Future<List<ChatMessage>> messages(String threadId) async => const [];
  @override
  Future<List<ChatThread>> threads() async => const [];
  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => {};
}

ChatThread _thread() =>
    ChatThread(id: '__LOCALID_err1', title: 'Err', modelId: 'muse', createdAt: 1, updatedAt: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<dynamic> start(StudioApi api) async {
    final app = AppState();
    final msgs = [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'hi')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];
    final run = app.runs.start(
      app: app,
      api: api,
      thread: _thread(),
      messages: msgs,
      opts: ChatOptions(),
      assistant: msgs.last,
    );
    for (var i = 0; i < 400 && run.alive; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return run;
  }

  test('a mid-stream server error before any text retries once and recovers', () async {
    final api = FlakyStreamApi(recoverOnSecond: true);
    final run = await start(api);
    expect(api.calls, 2);
    expect(run.error, isNull);
    expect(run.messages.last.text, 'Recovered answer');
    // The failed attempt's thinking was cleared: only the retry's remains.
    expect(run.messages.last.reasoning, 'thinking about it');
  });

  test('a persistent mid-stream server error is reported, not hidden as thinking', () async {
    final api = FlakyStreamApi();
    final run = await start(api);
    expect(api.calls, 2);
    expect(run.error, 'server is shutting down');
    expect(run.messages.last.text, isEmpty);
  });

  test('an SSE {"error": {...}} payload becomes a server_error event with a clean message', () async {
    HttpOverrides.global = null;
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((req) async {
      req.response.headers.contentType = ContentType('text', 'event-stream');
      final payload = jsonEncode({
        'error': {
          'message':
              'Engine protocol predict stream returned an error: {"message":"server is shutting down","type":"server_error","code":"server_shutdown"}'
        }
      });
      req.response.write('data: $payload\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    final api = StudioApi('http://127.0.0.1:${srv.port}', 'k');
    final events = await api.chatStream(messages: const [
      {'role': 'user', 'content': 'hi'}
    ]).toList();
    await srv.close(force: true);
    final errs = events.where((e) => e.key == 'server_error').toList();
    expect(errs, isNotEmpty);
    expect(errs.first.value, 'server is shutting down');
  });
}
