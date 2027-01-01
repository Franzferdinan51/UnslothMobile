import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/follow_up_queue.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/chat_thread_page.dart';
import 'package:unsloth_studio/widgets/follow_up_queue_bar.dart';

/// Streams whatever the script yields; new scripts are requested per run.
class QueuedFakeApi extends StudioApi {
  QueuedFakeApi(this.scripts) : super('http://127.0.0.1:1', 't');

  final List<Stream<MapEntry<String, String>> Function()> scripts;
  int calls = 0;
  int cancels = 0;
  final List<List<Map<String, dynamic>>> requests = [];

  @override
  Future<List<ModelInfo>> models() async => [
        ModelInfo(id: 'Duckets/Muse-Glimmer-1.5-30B', name: 'Muse Glimmer', loaded: true),
      ];

  @override
  Future<List<StudioProvider>> providers() async => [];

  @override
  Future<List<ChatMessage>> messages(String threadId) async => [];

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
    requests.add(messages);
    final i = calls < scripts.length ? calls : scripts.length - 1;
    calls++;
    return scripts[i]();
  }

  @override
  Future<void> saveThread(ChatThread t) async {}

  @override
  Future<void> syncMessages(String threadId, List<ChatMessage> msgs, {List<String> deletedIds = const [], bool pruneMissing = false}) async {}

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? body, Duration? timeout]) async => {};

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => {};

  @override
  Future<void> confirmToolCall({required String approvalId, required bool allow, String? sessionId}) async {}

  @override
  Future<void> cancelGeneration(String cancelId) async {
    cancels++;
  }
}

ChatThread _thread(String id) =>
    ChatThread(id: id, title: 'Queue test', modelId: 'Duckets/Muse-Glimmer-1.5-30B', createdAt: 1, updatedAt: 1);

List<ChatMessage> _turn() => [
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'hi')]),
      ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
    ];

QueuedFollowUp _item(String id, String text) => QueuedFollowUp(
      id: id,
      text: text,
      parts: [ChatPart('text', text)],
      createdAt: 1,
    );

Future<void> _waitIdle(AppState app, String threadId) async {
  for (var i = 0; i < 200 && (app.runs.isWorking(threadId) || app.runs.activeCount > 0); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Widget _wrap(Widget child, AppState app) => ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
        home: child,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('FollowUpQueue', () {
    test('FIFO add / takeFirst / order and persistence round trip', () async {
      final q = FollowUpQueue();
      await q.add('t1', _item('a', 'first'));
      await q.add('t1', _item('b', 'second'));
      await q.add('t1', _item('c', 'third'));
      expect(q.items('t1').map((e) => e.text), ['first', 'second', 'third']);

      await q.move('t1', 'c', -2);
      expect(q.items('t1').map((e) => e.text), ['third', 'first', 'second']);

      expect(q.takeFirst('t1')!.text, 'third');

      // A fresh instance restores the remaining queue from preferences.
      final q2 = FollowUpQueue();
      await q2.load('t1');
      expect(q2.items('t1').map((e) => e.text), ['first', 'second']);
      expect(q2.hasItems('t1'), isTrue);
    });

    test('attachments live in memory only and never hit preferences', () async {
      final q = FollowUpQueue();
      final withPic = QueuedFollowUp(
        id: 'p',
        text: 'look',
        parts: [ChatPart('text', 'look'), ChatPart('image_url', 'data:image/png;base64,AAAA')],
        attachments: const [{'id': 'a1'}],
        createdAt: 1,
      );
      await q.add('t2', withPic);
      expect(q.items('t2').single.persistable, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('unsloth.followup.t2'), isNull);
      final q2 = FollowUpQueue();
      await q2.load('t2');
      expect(q2.items('t2'), isEmpty);
    });

    test('mode toggles Queue <-> Steer and persists', () async {
      final q = FollowUpQueue();
      await q.loadMode();
      expect(q.mode, FollowUpMode.queue);
      await q.toggleMode();
      expect(q.mode, FollowUpMode.steer);
      final q2 = FollowUpQueue();
      await q2.loadMode();
      expect(q2.mode, FollowUpMode.steer);
      await q2.clear('t1');
    });

    test('label prefers the text and falls back to the attachment count', () {
      expect(_item('a', '  hello\n world ').label, 'hello world');
      const two = QueuedFollowUp(id: 'x', text: '', attachments: [{'id': 1}, {'id': 2}], createdAt: 0);
      expect(two.label, '2 attachments');
    });
  });

  group('ChatRuns auto-advance', () {
    test('a clean finish sends the next queued message on its own', () async {
      final api = QueuedFakeApi([
        () async* {
          yield const MapEntry('text', 'First reply');
        },
        () async* {
          yield const MapEntry('text', 'Second reply');
        },
      ]);
      final app = AppState();
      final t = _thread('__LOCALID_q1');
      final msgs = _turn();
      await app.followUpQueue.add(t.id, _item('q1', 'and then this'));
      app.runs.start(
        app: app,
        api: api,
        thread: t,
        messages: msgs,
        opts: ChatOptions(),
        assistant: msgs.last,
        active: ModelInfo(id: 'Duckets/Muse-Glimmer-1.5-30B', name: 'Muse Glimmer', loaded: true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await _waitIdle(app, t.id);

      expect(api.calls, 2);
      expect(app.followUpQueue.items(t.id), isEmpty);
      expect(msgs.map((m) => m.role).toList(), ['user', 'assistant', 'user', 'assistant']);
      expect(msgs[2].text, 'and then this');
      expect(msgs[3].text, 'Second reply');
      // The queued message travelled to the server as the next user turn.
      expect(api.requests.last.last['role'], 'user');
      expect(api.requests.last.last['content'].toString(), contains('and then this'));
    });

    test('Stop leaves the queue waiting instead of auto-sending', () async {
      final api = QueuedFakeApi([
        () async* {
          yield const MapEntry('text', 'partial');
          await Future<void>.delayed(const Duration(seconds: 30));
        },
      ]);
      final app = AppState();
      final t = _thread('__LOCALID_q2');
      final msgs = _turn();
      await app.followUpQueue.add(t.id, _item('q1', 'do not send yet'));
      app.runs.start(
        app: app,
        api: api,
        thread: t,
        messages: msgs,
        opts: ChatOptions(),
        assistant: msgs.last,
        active: ModelInfo(id: 'Duckets/Muse-Glimmer-1.5-30B', name: 'Muse Glimmer', loaded: true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      app.runs.stop(t.id);
      await _waitIdle(app, t.id);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(api.calls, 1);
      expect(app.followUpQueue.items(t.id).single.text, 'do not send yet');
      expect(msgs.length, 2);
    });
  });

  group('ChatThreadPage queue + steer', () {
    Future<void> pumpPage(WidgetTester tester, AppState app, ChatThread t) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_wrap(ChatThreadPage(thread: t), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('typing during a reply queues a follow-up and auto-sends it', (tester) async {
      final gate = Completer<void>();
      final api = QueuedFakeApi([
        () async* {
          yield const MapEntry('text', 'Working on it');
          await gate.future;
        },
        () async* {
          yield const MapEntry('text', 'Queued answer');
        },
      ]);
      final app = AppState();
      app.api = api;
      final t = _thread('__LOCALID_w1');
      await pumpPage(tester, app, t);

      await tester.enterText(find.byType(TextField), 'start');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);

      // Typing while the reply streams turns the send arrow into the follow-up
      // (queue) button.
      await tester.enterText(find.byType(TextField), 'then do this');
      await tester.pump();
      expect(find.byIcon(Icons.low_priority_rounded), findsWidgets);
      await tester.tap(find.byIcon(Icons.low_priority_rounded).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.byType(FollowUpQueueBar), findsOneWidget);
      expect(find.text('then do this'), findsOneWidget);
      expect(find.textContaining('QUEUED · 1 waiting'), findsOneWidget);

      // The reply finishes -> the queued message goes out by itself.
      gate.complete();
      for (var i = 0; i < 60 && api.calls < 2; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 120));
      expect(api.calls, 2);
      expect(tester.takeException(), isNull);
      expect(find.byType(FollowUpQueueBar), findsNothing);
      expect(find.textContaining('Queued answer'), findsOneWidget);
    });

    testWidgets('steer from the queue bar stops the reply and sends the item now', (tester) async {
      final secondGate = Completer<void>();
      final api = QueuedFakeApi([
        () async* {
          yield const MapEntry('text', 'Partial answer');
          await Future<void>.delayed(const Duration(seconds: 5));
        },
        () async* {
          yield const MapEntry('text', 'Steered reply');
          await secondGate.future;
        },
      ]);
      final app = AppState();
      app.api = api;
      final t = _thread('__LOCALID_w2');
      await pumpPage(tester, app, t);

      await tester.enterText(find.byType(TextField), 'start');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // Queue two follow-ups.
      await tester.enterText(find.byType(TextField), 'queued one');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.low_priority_rounded).last);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.enterText(find.byType(TextField), 'queued two');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.low_priority_rounded).last);
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.textContaining('QUEUED · 2 waiting'), findsOneWidget);

      // Steer the SECOND item (bolt inside the queue bar).
      final bolt = find.descendant(
        of: find.byType(FollowUpQueueBar),
        matching: find.byIcon(Icons.bolt_rounded),
      );
      await tester.tap(bolt.at(1));
      for (var i = 0; i < 80 && api.calls < 2; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 120));

      expect(api.cancels, greaterThanOrEqualTo(1));
      expect(api.calls, 2);
      expect(api.requests.last.last['content'].toString(), contains('queued two'));
      expect(find.textContaining('Steered reply'), findsOneWidget);
      // The other queued item is still waiting.
      expect(find.byType(FollowUpQueueBar), findsOneWidget);
      expect(find.textContaining('QUEUED · 1 waiting'), findsOneWidget);
      // Letting the steered reply finish auto-sends the remaining item too.
      secondGate.complete();
      for (var i = 0; i < 60 && api.calls < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 120));
      expect(api.calls, 3);
      expect(app.followUpQueue.items(t.id), isEmpty);
      await tester.pump(const Duration(milliseconds: 80));
      // Drain the cancelled script's timer before the test ends.
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('the Queue/Steer pill switches modes', (tester) async {
      final api = QueuedFakeApi([
        () async* {
          yield const MapEntry('text', 'ok');
        },
      ]);
      final app = AppState();
      app.api = api;
      final t = _thread('__LOCALID_w3');
      await pumpPage(tester, app, t);
      expect(find.text('Queue'), findsOneWidget);
      await tester.tap(find.text('Queue'));
      await tester.pump();
      expect(find.text('Steer'), findsOneWidget);
      expect(app.followUpQueue.mode, FollowUpMode.steer);
      expect(tester.takeException(), isNull);
    });
  });
}
