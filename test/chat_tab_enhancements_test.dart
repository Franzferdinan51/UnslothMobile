import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/chat_store.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/chat_page.dart';

ChatThread _th(String id, String title, int updated) =>
    ChatThread(id: id, title: title, modelId: 'muse/glimmer-30b', updatedAt: updated, createdAt: updated);

ChatMessage _msg(String role, String text) =>
    ChatMessage(id: 'm-$role', role: role, parts: [ChatPart('text', text)]);

Widget _wrap(Widget child, AppState app) => ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
        home: Scaffold(body: child),
      ),
    );

void _setSize(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}


class _PreviewApi extends StudioApi {
  _PreviewApi() : super('http://fake.local', 'test-token');

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/api/chat/threads') {
      final now = DateTime.now().millisecondsSinceEpoch;
      return {
        'threads': [
          {'id': 's1', 'title': 'Server chat', 'modelId': 'muse/glimmer', 'modelType': 'base', 'archived': false, 'createdAt': now, 'updatedAt': now},
        ],
      };
    }
    return {};
  }

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? body, Duration? timeout]) async {
    if (path == '/api/chat/messages:counts') {
      return {'countsByThreadId': {'s1': 9}};
    }
    if (path == '/api/chat/messages:batch') {
      return {
        'messagesByThreadId': {
          's1': [
            {'id': 'm1', 'role': 'assistant', 'content': 'Server side last reply'},
          ],
        },
      };
    }
    return {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ChatStore previews and offline search', () {
    test('previews returns last message text collapsed and message count', () async {
      final store = ChatStore();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.save(_th('a', 'Alpha', now), [
        _msg('user', 'Hello there'),
        _msg('assistant', '  The answer\n is   forty-two '),
      ]);
      final p = await store.previews();
      expect(p['a'], isNotNull);
      expect(p['a']!.count, 2);
      expect(p['a']!.text, 'The answer is forty-two');
    });

    test('previews labels a media-only latest message', () async {
      final store = ChatStore();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.save(_th('b', 'Photo chat', now), [
        _msg('user', 'look at this'),
        ChatMessage(
          id: 'm2',
          role: 'user',
          parts: [ChatPart('image_url', '', name: 'garden.png', mime: 'image/png')],
        ),
      ]);
      final p = await store.previews();
      expect(p['b']!.count, 2);
      expect(p['b']!.text, 'Photo · garden.png');
    });

    test('previews prefers the last non-empty text over older messages', () async {
      final store = ChatStore();
      await store.save(_th('c', 'Empty tail', DateTime.now().millisecondsSinceEpoch), [
        _msg('user', 'earlier words'),
        _msg('assistant', '   '),
      ]);
      final p = await store.previews();
      expect(p['c']!.text, 'earlier words');
    });

    test('previewFromText strips markdown markers and bounds length', () {
      expect(previewFromText('**The best** new [repo](https://x.y) `code`\n\nnext'), 'The best new repo code next');
      expect(previewFromText('# Heading\n> quote'), 'Heading quote');
      expect(previewFromText('   '), '');
      expect(previewFromText('a' * 200).length, 141);
    });

    test('searchIds matches stored message content and ignores short queries', () async {
      final store = ChatStore();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.save(_th('x', 'Garden log', now), [_msg('user', 'the tomatoes need water')]);
      await store.save(_th('y', 'Code help', now - 1000), [_msg('user', 'fix the flaky test')]);
      expect(await store.searchIds('tomatoes'), {'x'});
      expect(await store.searchIds('TOMATOES'), {'x'});
      expect(await store.searchIds('nope'), isEmpty);
      expect(await store.searchIds('t'), isEmpty);
    });
  });

  group('ChatPage enhancements', () {
    testWidgets('rows show last-message preview and message count offline', (tester) async {
      final store = ChatStore();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.save(_th('a', 'Alpha chat', now), [
        _msg('user', 'Hello'),
        _msg('assistant', 'Latest reply about tomatoes'),
      ]);
      final app = AppState();
      app.api = null;
      _setSize(tester, 390, 844);
      await tester.pumpWidget(_wrap(const ChatPage(), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull);
      expect(find.text('Alpha chat'), findsOneWidget);
      expect(find.text('Latest reply about tomatoes'), findsOneWidget);
      expect(find.textContaining('2 msgs'), findsOneWidget);
    });

    testWidgets('search filters chats by message content from the local archive', (tester) async {
      final store = ChatStore();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.save(_th('a', 'Alpha chat', now), [_msg('user', 'the tomatoes need water')]);
      await store.save(_th('b', 'Beta chat', now - 1000), [_msg('user', 'fix the flaky test')]);
      final app = AppState();
      app.api = null;
      _setSize(tester, 390, 844);
      await tester.pumpWidget(_wrap(const ChatPage(), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Alpha chat'), findsOneWidget);
      expect(find.text('Beta chat'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'tomatoes');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('Alpha chat'), findsOneWidget);
      expect(find.text('Beta chat'), findsNothing);
    });


    testWidgets('server-only chats get counts and previews from the batch endpoints', (tester) async {
      final app = AppState();
      app.api = _PreviewApi();
      _setSize(tester, 390, 844);
      await tester.pumpWidget(_wrap(const ChatPage(), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.text('Server chat'), findsOneWidget);
      expect(find.text('Server side last reply'), findsOneWidget);
      expect(find.textContaining('9 msgs'), findsOneWidget);
    });
    testWidgets('search shows empty-match message when nothing matches', (tester) async {
      final store = ChatStore();
      await store.save(_th('a', 'Alpha chat', DateTime.now().millisecondsSinceEpoch), [_msg('user', 'hello')]);
      final app = AppState();
      app.api = null;
      _setSize(tester, 390, 844);
      await tester.pumpWidget(_wrap(const ChatPage(), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.enterText(find.byType(TextField).first, 'zzzz');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('No chats match'), findsOneWidget);
    });
  });
}
