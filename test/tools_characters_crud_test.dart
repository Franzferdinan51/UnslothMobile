import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/characters_page.dart';
import 'package:unsloth_studio/ui/tools_page.dart';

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
  Future<List<ChatThread>> threads() async => const [];
}

Finder fieldWithLabel(String label) =>
    find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

Widget _wrap(Widget child, AppState app) {
  return ChangeNotifierProvider<AppState>.value(
    value: app,
    child: MaterialApp(
      theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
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

FakeStudioApi _charactersApi() {
  final api = FakeStudioApi();
  api.responses['/api/characters/personas'] = {'personas': []};
  api.responses['/api/characters'] = {
    'characters': [
      {'id': 'c1', 'name': 'Aria', 'description': 'Pilot', 'tags': ['scifi'], 'createdAt': 1, 'updatedAt': 2},
    ],
  };
  api.responses['/api/characters/assistant-templates'] = {
    'templates': [
      {'id': 'teacher', 'name': 'Teacher', 'category': 'Education', 'summary': 'Explains things step by step.', 'emoji': '🧑‍🏫'},
      {'id': 'coder', 'name': 'Coder', 'category': 'Tech', 'summary': 'Pairs on code.', 'emoji': '💻'},
    ],
  };
  return api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Characters templates & new character', () {
    testWidgets('Characters tab shows New / From template and template sheet creates a character', (tester) async {
      final api = _charactersApi();
      final app = AppState()..api = api;
      _setSize(tester, 360, 780);
      await tester.pumpWidget(_wrap(const CharactersPage(), app));
      await tester.pumpAndSettle();

      // Personas tab first: no character actions yet
      expect(find.text('From template'), findsNothing);

      await tester.tap(find.descendant(of: find.byType(SegmentedButton<int>), matching: find.text('Characters')));
      await tester.pumpAndSettle();
      expect(find.text('New character'), findsOneWidget);
      expect(find.text('From template'), findsOneWidget);
      expect(find.text('Aria'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('From template'));
      await tester.pumpAndSettle();
      expect(find.text('New from template'), findsOneWidget);
      expect(find.text('Teacher'), findsOneWidget);
      expect(find.text('Coder'), findsOneWidget);
      expect(find.text('Explains things step by step.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Teacher'));
      await tester.pumpAndSettle();
      final posted = api.calls.where((c) => c.method == 'POST' && c.path == '/api/characters/assistant-templates/teacher').toList();
      expect(posted, hasLength(1));
      // list refreshed after creation
      final charFetches = api.calls.where((c) => c.method == 'GET' && c.path == '/api/characters').length;
      expect(charFetches, greaterThanOrEqualTo(2));
      expect(tester.takeException(), isNull);

      // Landscape overflow check on the tab with actions
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('New character sheet validates and POSTs the new character', (tester) async {
      final api = _charactersApi();
      final app = AppState()..api = api;
      _setSize(tester, 360, 780);
      await tester.pumpWidget(_wrap(const CharactersPage(), app));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(SegmentedButton<int>), matching: find.text('Characters')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('New character'));
      await tester.pumpAndSettle();
      expect(find.text('New character'), findsWidgets);
      // Empty name does nothing
      await tester.tap(find.text('Create character'));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c.method == 'POST' && c.path == '/api/characters'), isEmpty);

      await tester.enterText(fieldWithLabel('Name'), 'Nova');
      await tester.enterText(fieldWithLabel('Description (optional)'), 'Space courier');
      await tester.tap(find.text('Create character'));
      await tester.pumpAndSettle();
      final posted = api.calls.where((c) => c.method == 'POST' && c.path == '/api/characters').toList();
      expect(posted, hasLength(1));
      final body = posted.single.body as Map<String, dynamic>;
      expect(body['name'], 'Nova');
      expect(body['description'], 'Space courier');
      expect(tester.takeException(), isNull);
    });
  });

  group('Prompts CRUD', () {
    FakeStudioApi promptsApi() {
      final api = FakeStudioApi();
      api.responses['/api/prompts/lists'] = {'lists': []};
      api.responses['/api/prompts/entries'] = {
        'entries': [
          {
            'id': 'e1',
            'name': 'Studio portrait',
            'text': 'A soft studio portrait with rim light',
            'createdAt': 100,
            'updatedAt': 200,
            'kind': 'image',
          },
        ],
      };
      api.responses['POST /api/mcp/servers/test'] = {'ok': true, 'tool_count': 3};
      return api;
    }

    testWidgets('New prompt PUTs an entry with generated id, name, text and timestamps', (tester) async {
      final api = promptsApi();
      final app = AppState()..api = api;
      _setSize(tester, 360, 780);
      await tester.pumpWidget(_wrap(const PromptsPage(), app));
      await tester.pumpAndSettle();
      expect(find.text('Studio portrait'), findsOneWidget);

      await tester.tap(find.byTooltip('New prompt'));
      await tester.pumpAndSettle();
      expect(find.text('New prompt'), findsOneWidget);

      await tester.enterText(fieldWithLabel('Name'), 'Neon alley');
      await tester.enterText(fieldWithLabel('Prompt'), 'Rainy neon alley at night, 35mm');
      await tester.tap(find.widgetWithText(ChoiceChip, 'image'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Create prompt'));
      await tester.tap(find.text('Create prompt'));
      await tester.pumpAndSettle();
      final puts = api.calls.where((c) => c.method == 'PUT' && c.path.startsWith('/api/prompts/entries/')).toList();
      expect(puts, hasLength(1));
      final body = puts.single.body as Map<String, dynamic>;
      expect(puts.single.path, '/api/prompts/entries/${body['id']}');
      expect(body['name'], 'Neon alley');
      expect(body['text'], 'Rainy neon alley at night, 35mm');
      expect(body['kind'], 'image');
      expect(body['createdAt'], isA<int>());
      expect(body['updatedAt'], isA<int>());
      expect(tester.takeException(), isNull);
    });

    testWidgets('Tapping an entry opens details; Edit saves over the same id and Delete confirms', (tester) async {
      final api = promptsApi();
      final app = AppState()..api = api;
      _setSize(tester, 360, 780);
      await tester.pumpWidget(_wrap(const PromptsPage(), app));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Studio portrait'));
      await tester.pumpAndSettle();
      expect(find.text('Inside'), findsNothing);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit prompt'), findsOneWidget);
      final nameField = tester.widget<TextField>(fieldWithLabel('Name'));
      expect(nameField.controller!.text, 'Studio portrait');
      final kindChip = tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'image'));
      expect(kindChip.selected, isTrue);

      await tester.enterText(fieldWithLabel('Prompt'), 'Updated portrait prompt');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final puts = api.calls.where((c) => c.method == 'PUT' && c.path == '/api/prompts/entries/e1').toList();
      expect(puts, hasLength(1));
      final body = puts.single.body as Map<String, dynamic>;
      expect(body['id'], 'e1');
      expect(body['createdAt'], 100);
      expect(body['text'], 'Updated portrait prompt');
      expect((body['updatedAt'] as int), greaterThan(200));

      // Re-open and delete
      await tester.tap(find.text('Studio portrait'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete prompt?'), findsOneWidget);
      // Cancel keeps it
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c.method == 'DELETE').isEmpty, isTrue);

      await tester.tap(find.text('Studio portrait'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      final deletes = api.calls.where((c) => c.method == 'DELETE' && c.path == '/api/prompts/entries/e1').toList();
      expect(deletes, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  });

  group('MCP add server sheet', () {
    testWidgets('Add server sheet tests the connection and POSTs the new server', (tester) async {
      final api = FakeStudioApi();
      api.responses['/api/mcp/servers/'] = [
        {'id': 's1', 'display_name': 'Local tools', 'url': 'http://127.0.0.1:9000/mcp', 'is_enabled': true},
      ];
      api.responses['POST /api/mcp/servers/test'] = {'ok': true, 'tool_count': 3};
      api.responses['POST /api/mcp/servers/'] = {'id': 's2', 'display_name': 'Docs MCP'};
      final app = AppState()..api = api;
      _setSize(tester, 360, 780);
      await tester.pumpWidget(_wrap(const McpServersPage(), app));
      await tester.pumpAndSettle();
      expect(find.text('Local tools'), findsOneWidget);

      await tester.tap(find.byTooltip('Add server'));
      await tester.pumpAndSettle();
      expect(find.text('Add MCP server'), findsOneWidget);

      await tester.enterText(fieldWithLabel('Display name'), 'Docs MCP');
      await tester.enterText(fieldWithLabel('Server URL'), 'https://docs.example.com/mcp');
      await tester.enterText(fieldWithLabel('Headers (optional)'), 'Authorization: Bearer abc\nX-Team: core');
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Test connection'));
      await tester.pumpAndSettle();
      expect(find.text('Connection OK · 3 tools'), findsOneWidget);
      final testCall = api.calls.firstWhere((c) => c.method == 'POST' && c.path == '/api/mcp/servers/test');
      expect((testCall.body as Map<String, dynamic>)['url'], 'https://docs.example.com/mcp');

      await tester.ensureVisible(find.text('Add server'));
      await tester.tap(find.text('Add server'));
      await tester.pumpAndSettle();
      final created = api.calls.where((c) => c.method == 'POST' && c.path == '/api/mcp/servers/').toList();
      expect(created, hasLength(1));
      final body = created.single.body as Map<String, dynamic>;
      expect(body['display_name'], 'Docs MCP');
      expect(body['url'], 'https://docs.example.com/mcp');
      expect(body['is_enabled'], isTrue);
      expect(body['use_oauth'], isFalse);
      expect(body['headers'], {'Authorization': 'Bearer abc', 'X-Team': 'core'});
      expect(tester.takeException(), isNull);

      // Landscape check
      await tester.tap(find.byTooltip('Add server'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
