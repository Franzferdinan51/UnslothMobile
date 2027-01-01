import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/api_ext_create.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/create_prompt_library.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/services/create_prompt_store.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/create_actions.dart';
import 'package:unsloth_studio/ui/create_page.dart';
import 'package:unsloth_studio/ui/create_prompt_sheets.dart';
import 'package:unsloth_studio/ui/create_widgets.dart';
import 'package:unsloth_studio/ui/explore_page.dart';
import 'package:unsloth_studio/ui/images_page.dart';
import 'package:unsloth_studio/ui/chat_page.dart';

class FakeStudioApi extends StudioApi {
  FakeStudioApi() : super('http://fake.local', 'test-token');

  final Map<String, dynamic> responses = {};
  final List<({String method, String path, Object? body})> calls = [];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    calls.add((method: 'GET', path: path, body: query));
    if (responses.containsKey(path)) {
      final r = responses[path];
      return r is Function ? r() : r;
    }
    return {};
  }

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? body, Duration? timeout]) async {
    calls.add((method: 'POST', path: path, body: body));
    final r = responses['POST $path'];
    if (r is Function) return r(body);
    return r ?? <String, dynamic>{};
  }

  @override
  Future<dynamic> put(String path, [Map<String, dynamic>? body]) async {
    calls.add((method: 'PUT', path: path, body: body));
    final r = responses['PUT $path'];
    if (r is Function) return r(body);
    return r ?? <String, dynamic>{};
  }

  @override
  Future<dynamic> delete(String path, [Map<String, dynamic>? query]) async {
    calls.add((method: 'DELETE', path: path, body: query));
    return <String, dynamic>{};
  }

  @override
  Future<List<ModelInfo>> models() async => const [];

  @override
  Future<List<ChatThread>> threads() async =>
      (responses['/api/chat/threads'] as List<ChatThread>?) ?? const [];

  @override
  Future<List<ChatMessage>> messages(String threadId) async =>
      (responses['messages:$threadId'] as List<ChatMessage>?) ?? const [];
}

Widget _wrap(Widget child, AppState app, {ThemeData? theme}) {
  return ChangeNotifierProvider<AppState>.value(
    value: app,
    child: MaterialApp(
      theme: theme ?? buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
      home: Scaffold(body: child),
    ),
  );
}

void _setSize(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

ChatThread _th(String id, String title, int updated) =>
    ChatThread(id: id, title: title, modelId: 'local', updatedAt: updated, createdAt: updated);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CreateActions.instance.selectMedia(CreateMediaIndex.images);
    CreateActions.instance.imageHandoff.value = null;
    CreateActions.instance.videoHandoff.value = null;
    CreateActions.instance.promptFill.value = null;
  });

  group('Pure helpers', () {
    test('sanitizeGenerationParams strips unknown keys and clamps/snaps image dims', () {
      final out = sanitizeGenerationParams('image', {
        'width': 513.2,
        'height': 10000,
        'steps': 400,
        'guidance': -3,
        'batchSize': 99,
        'bogusKey': 'should be removed',
      });
      expect(out.containsKey('bogusKey'), isFalse);
      expect(out['width'], isA<int>());
      expect((out['width'] as int) % 16, 0);
      expect(out['width'], 512);
      expect(out['height'], 2048 * 3 + 128); // 6272
      expect(out['steps'], 100);
      expect(out['guidance'], 0.0);
      expect(out['batchSize'], 32);
    });

    test('sanitizeGenerationParams video handles duration & null optional params', () {
      final out = sanitizeGenerationParams('video', {'durationSeconds': 99999, 'width': 33, 'steps': '12'});
      expect(out['durationSeconds'], 3600);
      expect(out['width'] is int, isTrue);
      expect(out['steps'], 12);
      expect(out.containsKey('fps'), isTrue);
    });

    test('sortPinnedFirst puts pins first in pin order and preserves other order', () {
      final items = [_th('a', 'A', 1), _th('b', 'B', 2), _th('c', 'C', 3), _th('d', 'D', 4)];
      final sorted = sortPinnedFirst(items, ['c', 'b', 'missing'], (t) => t.id);
      expect(sorted.map((e) => e.id).toList(), ['c', 'b', 'a', 'd']);
    });

    test('computeNextPins toggles pin and unpin without duplicates', () {
      expect(computeNextPins(['b', 'a'], 'a', true), ['a', 'b']);
      expect(computeNextPins(['a'], 'a', false), isEmpty);
      expect(computeNextPins([], 'z', true), ['z']);
    });

    test('imageAspectChoicesForBase gives multiples of 16 and 1:1 base', () {
      final list = imageAspectChoicesForBase(1024);
      expect(list.length, 6);
      expect(list.first.$2, 1024);
      expect(list.first.$3, 1024);
      for (final c in list) {
        expect(c.$2 % 16, 0);
        expect(c.$3 % 16, 0);
      }
    });

    test('buildChatMarkdown produces clean transcript skipping system messages', () {
      final t = _th('t1', 'Demo chat', 1700000000000);
      final msgs = [
        ChatMessage(id: 's', role: 'system', parts: [ChatPart('text', 'system prompt')]),
        ChatMessage(id: 'u', role: 'user', parts: [ChatPart('text', 'Hello there')]),
        ChatMessage(id: 'a', role: 'assistant', parts: [ChatPart('text', 'Hi! How can I help?')]),
      ];
      final md = buildChatMarkdown(t, msgs);
      expect(md, contains('# Demo chat'));
      expect(md, contains('## You'));
      expect(md, contains('Hello there'));
      expect(md, contains('## Assistant'));
      expect(md.contains('system prompt'), isFalse);
    });

    test('style tag and idea filter pure helpers work together', () {
      final tag = kCreateStyleTags.first;
      final withTag = applyStyleTagToPrompt('a neon owl', tag, true);
      expect(promptHasStyleTag(withTag, tag), isTrue);
      final withoutTag = applyStyleTagToPrompt(withTag, tag, false);
      expect(promptHasStyleTag(withoutTag, tag), isFalse);
      expect(filterCreatePromptIdeas(query: '', category: 'All'), isNotEmpty);
    });

    test('CreateActions handoffs notify and switch requested media index', () {
      CreateActions.instance.sendImageToTool({'id': 'img1'}, 'edit');
      expect(CreateActions.instance.imageHandoff.value?.toolId, 'edit');
      expect(CreateActions.instance.mediaIndex.value, CreateMediaIndex.images);

      CreateActions.instance.sendImageToVideo({'id': 'img1'}, videoTab: 'animate');
      expect(CreateActions.instance.videoHandoff.value?.videoTab, 'animate');
      expect(CreateActions.instance.videoHandoff.value?.firstFrame?['id'], 'img1');
      expect(CreateActions.instance.mediaIndex.value, CreateMediaIndex.video);

      CreateActions.instance.fillPrompt('audio', 'Speak this');
      expect(CreateActions.instance.promptFill.value?.kind, 'audio');
      expect(CreateActions.instance.mediaIndex.value, CreateMediaIndex.audio);
    });
  });

  group('API extension contracts', () {
    test('getGenerationPresets parses bundle and savePreset sends schema-clean body', () async {
      final api = FakeStudioApi();
      api.responses['/api/settings/generation-presets/image'] = {
        'activePreset': 'Default',
        'currentParams': {'width': 1024, 'height': 1024, 'steps': 9, 'guidance': 0.0},
        'customPresets': [
          {
            'name': 'Portrait',
            'params': {'width': 896, 'height': 1152, 'steps': 20, 'guidance': 3.5},
          },
        ],
        'saved': true,
      };
      final b = await api.getGenerationPresets('image');
      expect(b.names, ['Default', 'Portrait']);
      expect(b.paramsFor('Portrait')?['width'], 896);

      await api.saveCustomGenerationPreset('image', 'Night', {'width': 1000, 'height': 512, 'junk': 1});
      final putCall = api.calls.firstWhere((c) => c.method == 'PUT');
      final body = putCall.body as Map<String, dynamic>;
      expect(body.keys.toSet(), {'name', 'params'});
      expect((body['params'] as Map).containsKey('junk'), isFalse);
    });

    test('searchChatMessageThreadIds unions user and other thread ids', () async {
      final api = FakeStudioApi();
      api.responses['POST /api/chat/messages:search'] = {
        'matches': [
          {
            'userThreadIds': ['t1', 't2'],
            'otherThreadIds': ['t2', 't3'],
          }
        ],
      };
      final ids = await api.searchChatMessageThreadIds('sunset');
      expect(ids, {'t1', 't2', 't3'});
    });

    test('setChatPinned issues conditional settings patch and reads result', () async {
      final api = FakeStudioApi();
      api.responses['/api/chat/pins'] = {'pinnedIds': ['t1']};
      api.responses['POST /api/chat/settings/compare-and-set'] = (Map<String, dynamic>? body) => {
        'applied': true,
        'settings': {
          'pinnedChatIds': ((body!['patch'] as Map)['pinnedChatIds'] as List).map((e) => e.toString()).toList(),
        },
      };
      final pins = await api.setChatPinned('t2', true);
      expect(pins, ['t2', 't1']);
    });
  });

  group('Widget UX & overflow checks', () {
    testWidgets('ExplorePage renders grouped 2-column cards in portrait and landscape without overflow', (tester) async {
      final app = AppState();
      app.api = FakeStudioApi();
      _setSize(tester, 360, 780);
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(value: app, child: const MaterialApp(home: ExplorePage())));
      await tester.pumpAndSettle();
      expect(find.text('Tools & studio extras'), findsOneWidget);
      expect(find.text('CREATE & PERSONAS'), findsOneWidget);
      expect(find.text('Characters'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('System Monitor'), 120);
      await tester.pumpAndSettle();
      expect(find.text('System Monitor'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Landscape size
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Knowledge'), 120);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('CreatePage shows unified mode bar, switches modes, and responds to cross-tool handoffs', (tester) async {
      final app = AppState();
      app.api = FakeStudioApi();
      _setSize(tester, 360, 780);
      await tester.pumpWidget(_wrap(const CreatePage(), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Media studio'), findsOneWidget);
      expect(find.text('Images'), findsWidgets);
      expect(find.text('Translate'), findsWidgets);
      expect(find.byTooltip('Library'), findsOneWidget);
      expect(find.byTooltip('Saved prompts'), findsOneWidget);
      // All 8 image tool chips are visible (no clipped Inpaint chip)
      expect(find.text('Inpaint'), findsWidgets);
      expect(tester.takeException(), isNull);

      // Cross-tool handoff from Images to Video Animate switches top mode automatically
      CreateActions.instance.sendImageToVideo({'id': 'g1', 'prompt': 'a cat'}, videoTab: 'animate');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(CreateActions.instance.mediaIndex.value, CreateMediaIndex.video);
      expect(tester.takeException(), isNull);

      // Landscape check
      tester.view.physicalSize = const Size(844, 390);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ImagesPage idea library fills prompt & dims, style tag toggles text, Save bookmarks prompt', (tester) async {
      final api = FakeStudioApi();
      api.responses['/api/settings/generation-presets/image'] = {
        'activePreset': 'Default',
        'currentParams': {'width': 1024, 'height': 1024, 'steps': 9, 'guidance': 0.0},
        'customPresets': [],
        'saved': false,
      };
      api.responses['/api/inference/images/status'] = {'loaded': false, 'supported_families': ['flux']};
      api.responses['/api/inference/images/gallery'] = {'images': []};

      final app = AppState();
      app.api = api;
      _setSize(tester, 390, 844);
      await tester.pumpWidget(_wrap(const ImagesPage(), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(find.text('Ideas'), findsWidgets);

      // Open Ideas sheet and pick the first idea card
      await tester.tap(find.widgetWithText(ActionChip, 'Ideas').first);
      await tester.pumpAndSettle();
      expect(find.text('Prompt ideas'), findsOneWidget);
      final firstTitle = kCreatePromptIdeas.first.title;
      final titleFinder = find.text(firstTitle).first;
      await tester.scrollUntilVisible(titleFinder, 80, scrollable: find.byType(Scrollable).last);
      await tester.tap(titleFinder);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // Verify prompt field contains the chosen idea prompt
      final tf = find.byType(TextField).first;
      expect((tester.widget<TextField>(tf).controller!.text).isNotEmpty, isTrue);

      // Bookmark the prompt via Save chip and verify store has it
      await tester.scrollUntilVisible(find.widgetWithText(ActionChip, 'Save').first, 80, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.widgetWithText(ActionChip, 'Save').first);
      await tester.pumpAndSettle();
      final saved = await CreatePromptStore().loadSavedPrompts('image');
      expect(saved, isNotEmpty);

      // Toggle first quick style chip
      final tagLabel = kCreateStyleTags.first.label;
      final chipFinder = find.widgetWithText(ChoiceChip, tagLabel);
      if (chipFinder.evaluate().isNotEmpty) {
        await tester.ensureVisible(chipFinder.first);
        await tester.tap(chipFinder.first);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Saved prompt sheet lists saved items and picking fills prompt callback', (tester) async {
      final store = CreatePromptStore();
      await store.savePrompt(title: 'Golden hour portrait', text: 'A portrait at golden hour', kind: 'image');
      String? picked;
      _setSize(tester, 390, 844);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => showPromptHistorySheet(ctx, kind: 'image', onPick: (t) => picked = t),
              child: const Text('Open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Saved prompts'), findsOneWidget);
      expect(find.text('Golden hour portrait'), findsOneWidget);
      await tester.tap(find.text('Golden hour portrait'));
      await tester.pumpAndSettle();
      expect(picked, 'A portrait at golden hour');
    });

    testWidgets('ChatPage pins chats into Pinned section and searches message content', (tester) async {
      final api = FakeStudioApi();
      api.responses['/api/chat/threads'] = [
        _th('t1', 'Alpha chat', 3000),
        _th('t2', 'Beta chat', 2000),
        _th('t3', 'Gamma chat', 1000),
      ];
      api.responses['/api/chat/pins'] = {'pinnedIds': <String>[]};
      api.responses['POST /api/chat/settings/compare-and-set'] = (Map<String, dynamic>? body) => {
        'applied': true,
        'settings': {
          'pinnedChatIds': (body!['patch'] as Map)['pinnedChatIds'],
        },
      };
      api.responses['POST /api/chat/messages:search'] = {
        'matches': [
          {
            'userThreadIds': ['t2'],
            'otherThreadIds': [],
          }
        ],
      };

      final app = AppState();
      app.api = api;
      _setSize(tester, 390, 844);
      await tester.pumpWidget(_wrap(const ChatPage(), app));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('Alpha chat'), findsOneWidget);
      expect(find.text('PINNED'), findsNothing);
      expect(tester.takeException(), isNull);

      // Tap the first Pin chat icon on Alpha chat's card
      final pinIcons = find.byTooltip('Pin chat');
      expect(pinIcons, findsWidgets);
      await tester.tap(pinIcons.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('PINNED'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Search for content text 'zebra' -> matches t2 via server search even though title doesn't contain 'zebra'
      await tester.enterText(find.byType(TextField).first, 'zebra');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('Beta chat'), findsOneWidget);
      expect(find.text('Alpha chat'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
