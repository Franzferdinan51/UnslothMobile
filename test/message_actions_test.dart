import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/chat_thread_page.dart';

class ActionsFakeApi extends StudioApi {
  ActionsFakeApi(this.initial) : super('http://127.0.0.1:1', 't');

  final List<ChatMessage> initial;
  final List<List<String>> deletedSyncs = [];
  final List<int> syncedCounts = [];
  final List<bool> pruneFlags = [];

  @override
  Future<List<ModelInfo>> models() async => [
        ModelInfo(id: 'Duckets/Muse-Glimmer-1.5-30B', name: 'Muse Glimmer', loaded: true),
      ];

  @override
  Future<List<StudioProvider>> providers() async => [];

  @override
  Future<List<ChatMessage>> messages(String threadId) async => initial;

  @override
  Future<void> syncMessages(String threadId, List<ChatMessage> msgs, {List<String> deletedIds = const [], bool pruneMissing = false}) async {
    deletedSyncs.add(deletedIds);
    syncedCounts.add(msgs.length);
    pruneFlags.add(pruneMissing);
  }

  @override
  Future<void> saveThread(ChatThread t) async {}

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => {};

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? body, Duration? timeout]) async => {};
}

ChatMessage _msg(String id, String role, String text, {int minute = 5}) => ChatMessage(
      id: id,
      role: role,
      parts: [ChatPart('text', text)],
      createdAt: DateTime(2027, 1, 1, 14, minute),
    );

ChatThread _thread() =>
    ChatThread(id: '__LOCALID_m1', title: 'Actions', modelId: 'Duckets/Muse-Glimmer-1.5-30B', createdAt: 1, updatedAt: 1);

Future<AppState> _pump(WidgetTester tester, ActionsFakeApi api) async {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = AppState();
  app.api = api;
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
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('Edit & resend rewinds the chat, refills the composer and syncs deletions', (tester) async {
    final api = ActionsFakeApi([
      _msg('u1', 'user', 'first question', minute: 5),
      _msg('a1', 'assistant', 'first answer', minute: 6),
      _msg('u2', 'user', 'second question', minute: 7),
      _msg('a2', 'assistant', 'second answer', minute: 8),
    ]);
    await _pump(tester, api);

    expect(find.text('second answer'), findsOneWidget);
    // The user message carries its own action affordance.
    expect(find.text('Edit · Copy · Delete'), findsNWidgets(2));

    await tester.tap(find.text('Edit · Copy · Delete').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Your message · 14:07'), findsOneWidget);
    await tester.tap(find.text('Edit & resend'));
    await tester.pumpAndSettle();

    // Everything from the edited message on is gone; the text is in the composer.
    expect(find.text('second answer'), findsNothing);
    expect(find.text('first answer'), findsOneWidget);
    expect(find.text('first answer'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'second question');
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.deletedSyncs.last, ['u2', 'a2']);
    expect(api.syncedCounts.last, 2);
    expect(api.pruneFlags.last, isTrue, reason: 'Studio only prunes rows on a pruneMissing sync');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Delete reply asks first, removes just that reply and syncs the deletion', (tester) async {
    final api = ActionsFakeApi([
      _msg('u1', 'user', 'first question', minute: 5),
      _msg('a1', 'assistant', 'first answer', minute: 6),
      _msg('u2', 'user', 'second question', minute: 7),
      _msg('a2', 'assistant', 'second answer', minute: 8),
    ]);
    await _pump(tester, api);

    // The latest reply's action row ends with the More button.
    final more = find.descendant(
      of: find.byType(ListView),
      matching: find.byIcon(Icons.more_horiz_rounded),
    );
    await tester.ensureVisible(more.last);
    await tester.pumpAndSettle();
    await tester.tap(more.last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Reply · 14:08'), findsOneWidget);
    await tester.tap(find.text('Delete reply'));
    await tester.pumpAndSettle();

    expect(find.text('Delete reply?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('second answer'), findsNothing);
    expect(find.text('second question'), findsOneWidget);
    expect(find.text('first answer'), findsOneWidget);
    expect(api.deletedSyncs.last, ['a2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deleting a user message takes its reply along', (tester) async {
    final api = ActionsFakeApi([
      _msg('u1', 'user', 'first question', minute: 5),
      _msg('a1', 'assistant', 'first answer', minute: 6),
      _msg('u2', 'user', 'second question', minute: 7),
      _msg('a2', 'assistant', 'second answer', minute: 8),
    ]);
    await _pump(tester, api);

    await tester.tap(find.text('Edit · Copy · Delete').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete message + its reply'));
    await tester.pumpAndSettle();
    expect(find.text('Delete message and its reply?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('first question'), findsNothing);
    expect(find.text('first answer'), findsNothing);
    expect(find.text('second answer'), findsOneWidget);
    expect(api.deletedSyncs.last, ['u1', 'a1']);
    expect(tester.takeException(), isNull);
  });
}
