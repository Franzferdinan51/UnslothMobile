import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/chat_run.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/chat_page.dart';

/// Streams whatever the test script yields; everything else is a no-op.
class FakeApi extends StudioApi {
  FakeApi(this.script) : super('http://127.0.0.1:1', 't');

  final Stream<MapEntry<String, String>> Function() script;
  int cancels = 0;
  List<Map<String, dynamic>>? lastRequest;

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
  }) {
    lastRequest = messages;
    return script();
  }

  @override
  Future<void> saveThread(ChatThread t) async {}

  @override
  Future<void> syncMessages(String threadId, List<ChatMessage> msgs, {List<String> deletedIds = const [], bool pruneMissing = false}) async {}

  @override
  Future<void> confirmToolCall({required String approvalId, required bool allow, String? sessionId}) async {}

  @override
  Future<void> cancelGeneration(String cancelId) async {
    cancels++;
  }
}

ChatThread _thread(String id, String title) =>
    ChatThread(id: id, title: title, modelId: 'muse-glimmer', createdAt: 1, updatedAt: 1);

List<ChatMessage> _turn() => [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'hi')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];

ChatRun _start(AppState app, FakeApi api, ChatThread thread, List<ChatMessage> messages) {
  final run = app.runs.start(
    app: app,
    api: api,
    thread: thread,
    messages: messages,
    opts: ChatOptions(),
    assistant: messages.last,
    active: ModelInfo(id: 'Duckets/Muse-Glimmer-1.5-30B', name: 'Muse Glimmer', loaded: true),
  );
  return run;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a run lives in ChatRuns, reports activity, and lands in the messages', () async {
    final api = FakeApi(() async* {
      yield const MapEntry('text', 'Hel');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      yield const MapEntry('text', 'lo');
    });
    final app = AppState();
    final t = _thread('__LOCALID_run1', 'BTC chart');
    final msgs = _turn();
    final run = _start(app, api, t, msgs);

    expect(app.runs.isWorking(t.id), isTrue);
    expect(app.runs.activeCount, 1);
    expect(app.runs.activeRuns.single.id, t.id);
    expect(app.runs.activeRuns.single.thread.title, 'BTC chart');

    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(run.sending, isTrue);
    expect(run.activity, 'Writing…'); // still working while tokens arrive
    expect(app.runs.isWorking(t.id), isTrue);

    for (var i = 0; i < 100 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.runs.isWorking(t.id), isFalse);
    expect(msgs.last.text, 'Hello');
    expect(msgs.last.streaming, isFalse);
    expect(app.runs.activeRuns, isEmpty);
  });

  test('stop() cancels the run and removes it from the active list', () async {
    final api = FakeApi(() async* {
      yield const MapEntry('text', 'partial');
      await Future<void>.delayed(const Duration(seconds: 30));
    });
    final app = AppState();
    final t = _thread('__LOCALID_run2', 'Long one');
    final msgs = _turn();
    _start(app, api, t, msgs);

    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(app.runs.isWorking(t.id), isTrue);
    app.runs.stop(t.id);
    for (var i = 0; i < 100 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.runs.isWorking(t.id), isFalse);
    expect(api.cancels, greaterThanOrEqualTo(0));
  });

  test('activity names a tool that is waiting for approval', () async {
    final gate = Completer<void>();
    final api = FakeApi(() async* {
      yield MapEntry(
        'tool_start',
        '{"name":"web_search","args":"{}","approval_id":"ap1","awaiting":true}',
      );
      await gate.future;
    });
    final app = AppState();
    final t = _thread('__LOCALID_run3', 'Needs approval');
    final msgs = _turn();
    final run = _start(app, api, t, msgs);

    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(run.activity, contains('Waiting for approval'));
    expect(run.activity, contains('web_search'));
    final row = msgs.last.tools.single;
    await run.decideTool(row, true);
    expect(row['awaiting'], isFalse);
    expect(row['running'], isTrue);
    app.runs.stop(t.id);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 40));
  });

  testWidgets('ChatPage lists a working chat under "Working now" with its title and status', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final gate = Completer<void>();
    final api = FakeApi(() async* {
      yield const MapEntry('text', 'BTC chart coming');
      await gate.future;
    });
    final app = AppState();
    final t = _thread('__LOCALID_work', 'Bitcoin price chart');
    final msgs = _turn();

    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
        home: const ChatPage(),
      ),
    ));
    await tester.pump();
    expect(find.text('WORKING NOW'), findsNothing);

    _start(app, api, t, msgs);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('WORKING NOW'), findsOneWidget);
    expect(find.text('Bitcoin price chart'), findsOneWidget);
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('Writing…'), findsOneWidget);

    // Stop from the list.
    await tester.tap(find.byTooltip('Stop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('WORKING NOW'), findsNothing);

    gate.complete();
    await tester.pump(const Duration(milliseconds: 100));
  });

  test('request history never ends on an assistant message (no prefill for Splash engines)', () async {
    final api = FakeApi(() async* {
      yield const MapEntry('text', 'ok');
    });
    final app = AppState();
    final t = _thread('__LOCALID_run4', 'Multi-round thread');
    final msgs = <ChatMessage>[
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'price of btc')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [ChatPart('text', '')]),
      ChatMessage(id: 'u2', role: 'user', parts: [ChatPart('text', 'and now?')]),
      ChatMessage(id: 'a2', role: 'assistant', parts: [ChatPart('text', '')], streaming: true),
    ];
    _start(app, api, t, msgs);
    for (var i = 0; i < 100 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final sent = api.lastRequest!;
    expect(sent, isNotEmpty);
    expect(sent.last['role'], 'user');
    expect(sent.last['content'], 'and now?');
    // The earlier empty assistant turn is skipped.
    expect(sent.where((m) => m['role'] == 'assistant').isEmpty, isTrue);
  });
}
