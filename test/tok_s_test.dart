import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/chat_thread_page.dart';

class TokFakeApi extends StudioApi {
  TokFakeApi(this.script) : super('http://127.0.0.1:1', 't');
  final Stream<MapEntry<String, String>> Function() script;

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
  }) => script();

  @override
  Future<void> saveThread(ChatThread t) async {}

  @override
  Future<void> syncMessages(String threadId, List<ChatMessage> msgs,
      {List<String> deletedIds = const [], bool pruneMissing = false}) async {}

  @override
  Future<List<ModelInfo>> models() async => [
        ModelInfo(id: 'Duckets/Muse-Glimmer-1.5-30B', name: 'Muse Glimmer', loaded: true),
      ];

  @override
  Future<List<StudioProvider>> providers() async => [];

  @override
  Future<List<ChatMessage>> messages(String threadId) async => const [];

  @override
  Future<List<ChatThread>> threads() async => const [];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => {};
}

ChatThread _thread() => ChatThread(id: '__LOCALID_tok1', title: 'Speed', modelId: 'muse', createdAt: 1, updatedAt: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a finished run records tok/s from the usage chunk and keeps it in the local archive', () async {
    final api = TokFakeApi(() async* {
      yield const MapEntry('text', 'one two three four ');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      yield const MapEntry('text', 'five six seven eight');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      yield const MapEntry('usage', '{"prompt_tokens": 11, "completion_tokens": 24}');
    });
    final app = AppState();
    final t = _thread();
    final msgs = [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'count')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];
    final run = app.runs.start(
      app: app,
      api: api,
      thread: t,
      messages: msgs,
      opts: ChatOptions(),
      assistant: msgs.last,
      active: ModelInfo(id: 'Duckets/Muse-Glimmer-1.5-30B', name: 'Muse Glimmer', loaded: true),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    // Live estimate appears before the usage chunk arrives.
    expect(run.tokS, isNotNull);
    expect(run.tokS!, greaterThan(0));

    for (var i = 0; i < 100 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.runs.isWorking(t.id), isFalse);
    expect(run.completionTokens, 24);
    expect(run.promptTokens, 11);
    final m = msgs.last;
    expect(m.outTokens, 24);
    expect(m.tokS, isNotNull);
    expect(m.tokS!, greaterThan(0));
    // 24 tokens over the ~0.24s between first token and finish: far faster
    // than 1 tok/s, and plausibly under 500.
    expect(m.tokS!, inInclusiveRange(1, 500));

    // Local archive round-trip keeps the speed figure.
    final back = ChatMessage.fromLocalJson(m.toLocalJson());
    expect(back.tokS, closeTo(m.tokS!, 0.0001));
    expect(back.outTokens, 24);
  });

  test('without a usage chunk the finish still gets an estimated tok/s', () async {
    final api = TokFakeApi(() async* {
      yield MapEntry('text', 'abcd' * 20);
      await Future<void>.delayed(const Duration(milliseconds: 160));
    });
    final app = AppState();
    final t = _thread();
    final msgs = [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'go')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];
    app.runs.start(
      app: app,
      api: api,
      thread: t,
      messages: msgs,
      opts: ChatOptions(),
      assistant: msgs.last,
    );
    for (var i = 0; i < 100 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(msgs.last.outTokens, isNull);
    expect(msgs.last.tokS, isNotNull);
    expect(msgs.last.tokS!, greaterThan(0));
  });

  test('a tool-round run rates each assistant bubble on its own round and prefers Studio timings', () async {
    final api = TokFakeApi(() async* {
      yield const MapEntry('reasoning', 'thinking about the question');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      yield const MapEntry('text', 'Let me search that.');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      // Round 1 final chunk: Studio usage + engine timings.
      yield const MapEntry(
          'usage',
          '{"usage":{"prompt_tokens":10,"completion_tokens":50},'
              '"timings":{"source":"studio","predicted_n":50,"predicted_per_second":120.0}}');
      yield const MapEntry('tool_round_end', '{}');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      yield const MapEntry('text', 'Here is the answer you asked for.');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      yield const MapEntry(
          'usage',
          '{"usage":{"prompt_tokens":10,"completion_tokens":20},'
              '"timings":{"source":"studio","predicted_n":20,"predicted_per_second":140.5}}');
    });
    final app = AppState();
    final t = _thread();
    final msgs = [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'search something')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];
    app.runs.start(
      app: app,
      api: api,
      thread: t,
      messages: msgs,
      opts: ChatOptions(),
      assistant: msgs.last,
    );
    for (var i = 0; i < 200 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.runs.isWorking(t.id), isFalse);
    final assistants = msgs.where((m) => m.role == 'assistant').toList();
    expect(assistants.length, 2);
    // Round 1 was locked on its own bubble when the tool round ended.
    expect(assistants[0].tokS, closeTo(120.0, 0.001));
    expect(assistants[0].outTokens, 50);
    // Round 2 shows the engine rate, not wall-clock (the 400 ms tool gap would
    // have dragged a wall-clock figure miles below the engine's 140 tok/s).
    expect(assistants[1].tokS, closeTo(140.5, 0.001));
    expect(assistants[1].outTokens, 20);
  });

  test('wall-clock fallback also restarts after a tool round', () async {
    final api = TokFakeApi(() async* {
      yield const MapEntry('text', 'round one text here');
      yield const MapEntry('tool_round_end', '{}');
      // Model-side tool work takes 600 ms: must not count against round two.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      yield const MapEntry('text', 'round two text here');
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    final app = AppState();
    final t = _thread();
    final msgs = [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'go')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];
    app.runs.start(app: app, api: api, thread: t, messages: msgs, opts: ChatOptions(), assistant: msgs.last);
    for (var i = 0; i < 200 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final assistants = msgs.where((m) => m.role == 'assistant').toList();
    expect(assistants.length, 2);
    expect(assistants[1].tokS, isNotNull);
    // Round two: 20 chars => 5 tokens over ~0.2 s: well above the 8 tok/s a
    // run-wide span including the 600 ms tool gap would have produced.
    expect(assistants[1].tokS!, greaterThan(12));
  });

  test('a tool wait after the last token does not drag the round rate down', () async {
    final api = TokFakeApi(() async* {
      yield MapEntry('text', 'abcd' * 30); // 120 chars => 30 tokens
      await Future<void>.delayed(const Duration(milliseconds: 100));
      yield MapEntry('text', 'abcd' * 30);
      // The model stopped talking; Studio runs a slow tool (800 ms) before
      // emitting usage. That wait is not generation time.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      yield const MapEntry('usage', '{"prompt_tokens": 5, "completion_tokens": 60}');
    });
    final app = AppState();
    final t = _thread();
    final msgs = [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'run a tool')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];
    app.runs.start(app: app, api: api, thread: t, messages: msgs, opts: ChatOptions(), assistant: msgs.last);
    for (var i = 0; i < 200 && app.runs.isWorking(t.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(msgs.last.outTokens, 60);
    expect(msgs.last.tokS, isNotNull);
    // 60 tokens over ~0.1 s of streaming; including the 0.8 s tool wait would
    // have reported ~66 tok/s or less — require clearly more than that.
    expect(msgs.last.tokS!, greaterThan(200));
  });

  testWidgets('tok/s sits under the reply, not beside the stop button, and the actions sheet repeats it', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = TokFakeApi(() async* {});
    final app = AppState();
    app.api = api;
    await app.chatStore.save(_thread(), [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'hi')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [ChatPart('text', 'Hello there')])..tokS = 31.4,
    ]);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
        home: ChatThreadPage(thread: _thread()),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 200));
    // Footer under the reply carries it; the composer/stop row does not.
    expect(find.textContaining('31.4 tok/s'), findsOneWidget);
    expect(find.textContaining('11 chars · ~3 tokens · 31.4 tok/s'), findsOneWidget);
    expect(find.textContaining(':').evaluate().where((e) {
      final w = e.widget as Text;
      return (w.data ?? '').contains('tok/s') && !(w.data ?? '').contains('chars');
    }), isEmpty);
    // It's also in the message actions sheet.
    final moreBtn = find.byWidgetPredicate((w) =>
        w is Icon && w.icon == Icons.more_horiz_rounded && w.size == 15);
    expect(moreBtn, findsOneWidget);
    await tester.tap(moreBtn);
    await tester.pumpAndSettle();
    expect(find.text('Generation speed'), findsOneWidget);
    expect(find.textContaining('31.4 tok/s'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
