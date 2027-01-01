import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/system_prompt.dart';

/// Proves the default system prompt (persona + GenUI card contract) is what
/// actually goes out on the wire for a normal chat request.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null);

  test('chat request carries the default system prompt with GenUI by default', () async {
    final captured = Completer<Map<String, dynamic>>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (!captured.isCompleted) captured.complete(jsonDecode(body) as Map<String, dynamic>);
      req.response.statusCode = 200;
      req.response.headers.set('content-type', 'text/event-stream');
      req.response.write('data: {"choices":[{"delta":{"content":"ok"}}]}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });

    final api = StudioApi('http://127.0.0.1:${server.port}', 'test-token');
    final sub = api
        .chatStream(
          messages: [
            {'role': 'user', 'content': 'hi'},
          ],
          model: 'test-model',
          systemPrompt: composeSystemPrompt(ChatOptions().systemPrompt),
        )
        .listen((_) {}, onError: (_) {});

    final body = await captured.future.timeout(const Duration(seconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await sub.cancel();
    await server.close(force: true);

    final messages = (body['messages'] as List).cast<Map>();
    expect(messages.first['role'], 'system');
    final system = messages.first['content'] as String;
    expect(system, contains('Unsloth Studio mobile app'));
    expect(system, contains('tagged genui'));
    expect(system, contains('{"type":"chart"'));
    expect(messages[1]['role'], 'user');
    expect(messages[1]['content'], 'hi');

    // A custom prompt in the chat options replaces the persona but keeps GenUI.
    final custom = composeSystemPrompt('Answer like a terse engineer.');
    expect(custom.startsWith('Answer like a terse engineer.'), isTrue);
    expect(custom, contains('tagged genui'));
  });
}
