import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/chat_attachments.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/chat_tools_sheet.dart';
import 'package:unsloth_studio/widgets/chat_attachments_ui.dart';

/// A 1x1 transparent PNG.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9wD+oIh3AAAAAElFTkSuQmCC',
);

PendingAttachment _att(AttachmentKind kind, String name, String mime, Uint8List bytes, {String? text, String? audioFormat}) =>
    PendingAttachment(
      id: 'a1',
      kind: kind,
      name: name,
      mime: mime,
      bytes: bytes,
      text: text,
      audioFormat: audioFormat,
    );

class _FakeApi extends StudioApi {
  _FakeApi(this.servers) : super('http://fake.local', 'test-token');
  final List<Map<String, dynamic>> servers;

  @override
  Future<List<Map<String, dynamic>>> mcpServers() async => servers;

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/api/mcp/servers/') return servers;
    return <String, dynamic>{};
  }
}

Widget _wrap(Widget child, AppState app) => ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
        home: Scaffold(body: child),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Chat options — MCP', () {
    test('flipping MCP on is enough to enable it', () {
      final o = ChatOptions()..mcpEnabled = true;
      expect(o.hasTools, isTrue, reason: 'MCP alone must light the tools chip');
      expect(o.activeChips, contains('MCP'));
      final req = o.toRequest();
      expect(req['enable_tools'], isTrue);
      expect(req['mcp_enabled'], isTrue);
      expect(req.containsKey('mcp_server_ids'), isFalse, reason: 'no ids means every enabled server');
    });

    test('picking servers narrows the request', () {
      final o = ChatOptions()
        ..mcpEnabled = true
        ..mcpServerIds.addAll(['s1', 's2']);
      final req = o.toRequest();
      expect(req['mcp_enabled'], isTrue);
      expect(req['mcp_server_ids'], ['s1', 's2']);
    });

    test('options survive a JSON round trip', () {
      final o = ChatOptions()
        ..mcpEnabled = true
        ..temperature = 0.3
        ..maxTokens = 512
        ..seed = 7;
      o.mcpServerIds.add('s1');
      o.tools
        ..clear()
        ..add('web_search');
      final back = ChatOptions.fromJson(jsonDecode(jsonEncode(o.toJson())) as Map<String, dynamic>);
      expect(back.mcpEnabled, isTrue);
      expect(back.mcpServerIds, {'s1'});
      expect(back.tools, {'web_search'});
      expect(back.temperature, closeTo(0.3, 1e-9));
      expect(back.maxTokens, 512);
      expect(back.seed, 7);
    });
  });

  group('Chat attachments — typing', () {
    test('kind comes from mime or extension', () {
      expect(attachmentKindFor('photo.png', attachmentMimeFor('photo.png')), AttachmentKind.image);
      expect(attachmentKindFor('clip.mp4', attachmentMimeFor('clip.mp4')), AttachmentKind.video);
      expect(attachmentKindFor('note.mp3', attachmentMimeFor('note.mp3')), AttachmentKind.audio);
      expect(attachmentKindFor('notes.md', attachmentMimeFor('notes.md')), AttachmentKind.text);
      expect(attachmentKindFor('report.pdf', attachmentMimeFor('report.pdf')), AttachmentKind.document);
      expect(attachmentKindFor('blob.bin', attachmentMimeFor('blob.bin')), AttachmentKind.document);
    });

    test('per-kind caps are ordered sensibly', () {
      expect(maxAttachmentBytes(AttachmentKind.image), 10 * 1024 * 1024);
      expect(maxAttachmentBytes(AttachmentKind.video), greaterThan(maxAttachmentBytes(AttachmentKind.image)));
      expect(formatAttachmentSize(2048), '2 KB');
    });
  });

  group('Chat attachments — request parts', () {
    test('image becomes an image_url part', () {
      final a = _att(AttachmentKind.image, 'photo.png', 'image/png', _png);
      final m = ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'what is this?'), a.toPart()]);
      final content = m.inferenceContent() as List;
      expect(content.first, {'type': 'text', 'text': 'what is this?'});
      expect(content[1]['type'], 'image_url');
      expect((content[1]['image_url'] as Map)['url'], startsWith('data:image/png;base64,'));
    });

    test('video becomes a video_url part with an inline data uri', () {
      final a = _att(AttachmentKind.video, 'clip.mp4', 'video/mp4', Uint8List.fromList([0, 1, 2, 3]));
      final m = ChatMessage(id: 'u1', role: 'user', parts: [a.toPart()]);
      final content = m.inferenceContent() as List;
      expect(content, hasLength(1));
      expect(content.first['type'], 'video_url');
      expect((content.first['video_url'] as Map)['url'], startsWith('data:video/mp4;base64,'));
    });

    test('audio becomes an input_audio part with base64 data and format', () {
      final a = _att(AttachmentKind.audio, 'note.mp3', 'audio/mpeg', Uint8List.fromList([1, 2, 3]), audioFormat: 'mp3');
      final m = ChatMessage(id: 'u1', role: 'user', parts: [a.toPart()]);
      final content = m.inferenceContent() as List;
      final part = content.first as Map;
      expect(part['type'], 'input_audio');
      expect(part['studio_replay'], isTrue);
      expect((part['input_audio'] as Map)['format'], 'mp3');
      expect((part['input_audio'] as Map)['data'], base64Encode([1, 2, 3]));
    });

    test('text files are inlined as readable text for local models', () {
      final a = _att(AttachmentKind.text, 'notes.md', 'text/markdown', Uint8List.fromList(utf8.encode('# Hello\nworld')),
          text: '# Hello\nworld');
      final m = ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'summarize'), a.toPart()]);
      final content = m.inferenceContent() as List;
      expect(content[0], {'type': 'text', 'text': 'summarize'});
      expect(content[1]['type'], 'text');
      expect(content[1]['text'], contains('Attached file: notes.md'));
      expect(content[1]['text'], contains('# Hello'));
    });

    test('PDFs become input_document parts', () {
      final a = _att(AttachmentKind.document, 'paper.pdf', 'application/pdf', Uint8List.fromList([37, 80, 68, 70]));
      final m = ChatMessage(id: 'u1', role: 'user', parts: [a.toPart()]);
      final content = m.inferenceContent() as List;
      final part = content.first as Map;
      expect(part['type'], 'input_document');
      final d = part['input_document'] as Map;
      expect(d['filename'], 'paper.pdf');
      expect(d['media_type'], 'application/pdf');
      expect(d['file_data'], startsWith('data:application/pdf;base64,'));
    });

    test('plain text only messages still send a string', () {
      final m = ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'hi')]);
      expect(m.inferenceContent(), 'hi');
      expect(m.hasMedia, isFalse);
    });

    test('attachment records carry Studio display content', () {
      final img = _att(AttachmentKind.image, 'p.png', 'image/png', _png).toAttachmentRecord();
      expect(img['type'], 'image');
      expect(img['name'], 'p.png');
      expect(img['contentType'], 'image/png');
      expect(((img['content'] as List).first as Map)['type'], 'image');
      final pdf = _att(AttachmentKind.document, 'a.pdf', 'application/pdf', Uint8List.fromList([1])).toAttachmentRecord();
      final c = (pdf['content'] as List).first as Map;
      expect(c['type'], 'data');
      expect(c['mimeType'], 'application/pdf');
    });
  });

  group('Chat attachments — parsing and archive', () {
    test('inference parts parse back into media parts', () {
      final parts = ChatMessage.parseContent([
        {'type': 'text', 'text': 'look'},
        {'type': 'image_url', 'image_url': {'url': 'data:image/png;base64,AAAA'}},
        {'type': 'video_url', 'video_url': {'url': 'data:video/mp4;base64,AAAA'}},
        {'type': 'input_audio', 'input_audio': {'data': 'AAAA', 'format': 'wav'}},
        {'type': 'input_document', 'input_document': {'file_data': 'data:application/pdf;base64,AAAA', 'filename': 'a.pdf', 'media_type': 'application/pdf'}},
      ]);
      expect(parts.map((p) => p.type).toList(), ['text', 'image_url', 'video_url', 'audio', 'document']);
      expect(parts[1].isMedia, isTrue);
      expect(parts[2].mime, 'video/mp4');
      expect(parts[3].format, 'wav');
      expect(parts[4].name, 'a.pdf');
      expect(parts[4].mime, 'application/pdf');
      final m = ChatMessage(id: 'x', role: 'user', parts: parts);
      expect(m.text, 'look');
      expect(m.mediaParts, hasLength(4));
    });

    test('large payloads are not written to the local archive', () {
      final big = 'data:image/png;base64,${'A' * 300000}';
      final m = ChatMessage(
        id: 'u1',
        role: 'user',
        parts: [ChatPart('image_url', big, name: 'big.png', mime: 'image/png')],
        attachments: [
          {
            'id': 'att_1',
            'type': 'image',
            'name': 'big.png',
            'content': [{'type': 'image', 'image': big}],
          }
        ],
      );
      final local = m.toLocalJson();
      final content = local['content'] as List;
      expect((content.first as Map)['image_url'], {'url': ''});
      expect((content.first as Map)['name'], 'big.png');
      final att = (local['attachments'] as List).first as Map;
      expect(att.containsKey('content'), isFalse);
      expect(att['name'], 'big.png');

      final back = ChatMessage.fromLocalJson(Map<String, dynamic>.from(local));
      expect(back.mediaParts, hasLength(1));
      expect(back.mediaParts.first.name, 'big.png');
      expect(back.mediaParts.first.text, isEmpty, reason: 'blank payload is not sent again');
      expect(back.inferenceContent(), '');
    });

    test('sync keeps the media parts', () {
      final a = _att(AttachmentKind.image, 'p.png', 'image/png', _png);
      final m = ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'hi'), a.toPart()]);
      final sync = m.toSyncJson('t1');
      final content = jsonDecode(sync['content'] as String) as List;
      expect(content[0], {'type': 'text', 'text': 'hi'});
      expect(content[1]['type'], 'image_url');
    });

    test('media summary gives titles and previews', () {
      expect(chatMediaSummary([ChatPart('image_url', 'data:image/png;base64,AA')]), 'Photo');
      expect(chatMediaSummary([ChatPart('image_url', 'x'), ChatPart('image_url', 'y')]), '2 photos');
      expect(chatMediaSummary([ChatPart('image_url', 'x'), ChatPart('document', 'y', name: 'a.pdf', mime: 'application/pdf')]), '2 attachments');
      expect(chatMediaSummary([ChatPart('audio', 'AA', name: 'memo.mp3', mime: 'audio/mpeg')]), 'Audio · memo.mp3');
    });
  });

  group('Chat attachments — widgets', () {
    testWidgets('media parts render in a bubble without overflow', (tester) async {
      final app = AppState();
      final img = _att(AttachmentKind.image, 'p.png', 'image/png', _png).toPart();
      final vid = ChatPart('video_url', 'data:video/mp4;base64,AAAA', name: 'clip.mp4', mime: 'video/mp4', sizeBytes: 2048);
      final aud = ChatPart('audio', base64Encode([1, 2, 3]), name: 'memo.mp3', mime: 'audio/mpeg', format: 'mp3', sizeBytes: 1024);
      final doc = ChatPart('document', 'hello', name: 'notes.txt', mime: 'text/plain', sizeBytes: 5);
      await tester.pumpWidget(_wrap(
        SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: ChatMediaView(parts: [img, vid, aud, doc]),
        ),
        app,
      ));
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Video · clip.mp4'), findsOneWidget);
      expect(find.text('Audio · memo.mp3'), findsOneWidget);
      expect(find.text('Text file · notes.txt'), findsOneWidget);
    });

    testWidgets('pending strip lists files and removes on tap', (tester) async {
      final app = AppState();
      final removed = <String>[];
      final a = _att(AttachmentKind.image, 'photo.png', 'image/png', _png);
      await tester.pumpWidget(_wrap(
        PendingAttachmentStrip(attachments: [a], onRemove: removed.add),
        app,
      ));
      expect(find.text('photo.png'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove photo.png'));
      expect(removed, ['a1']);
    });

    testWidgets('turning MCP on pre-selects servers and Apply enables it', (tester) async {
      tester.view.physicalSize = const Size(440, 1500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _FakeApi([
        {'id': 's1', 'display_name': 'Unsloth Docs'},
        {'id': 's2', 'display_name': 'Context7'},
      ]);
      final app = AppState()..api = api;
      ChatOptions? out;
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    out = await showChatToolsSheet(ctx, initial: ChatOptions(), api: api);
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      // Scroll to the MCP section.
      final scrollable = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('Use MCP servers'), 250, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use MCP servers'));
      await tester.pumpAndSettle();
      // Both servers were ticked on when the switch was flipped.
      final chip1 = tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Unsloth Docs'));
      final chip2 = tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Context7'));
      expect(chip1.selected, isTrue);
      expect(chip2.selected, isTrue);
      expect(find.textContaining('2 servers picked'), findsOneWidget);
      // Drop one, then apply.
      await tester.tap(find.widgetWithText(FilterChip, 'Context7'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Apply to this chat'), 250, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply to this chat'));
      await tester.pumpAndSettle();
      expect(out, isNotNull);
      expect(out!.mcpEnabled, isTrue);
      expect(out!.mcpServerIds, {'s1'});
      expect(out!.toRequest()['mcp_enabled'], isTrue);
      expect(out!.toRequest()['mcp_server_ids'], ['s1']);
    });
  });


  group('chat tool toggles (v1.1)', () {
    test('toRequest sends the real Studio tool names', () {
      final o = ChatOptions();
      final req = o.toRequest();
      final enabled = (req['enabled_tools'] as List).cast<String>();
      expect(enabled, containsAll([
        'web_search',
        'python',
        'terminal',
        'edit_file',
        'view_image',
        'generate_image',
        'edit_picture',
        'ask_user',
        'update_todos',
        'search_conversation',
        'read_skill',
        'search_knowledge_base',
      ]));
      // Video is opt-in.
      expect(enabled, isNot(contains('generate_video')));
      o.tools.add('video_generation');
      expect((o.toRequest()['enabled_tools'] as List).cast<String>(), contains('generate_video'));
      // Switching a tool off drops its server names.
      o.tools.remove('skills');
      o.tools.remove('image_generation');
      final after = (o.toRequest()['enabled_tools'] as List).cast<String>();
      expect(after, isNot(contains('read_skill')));
      expect(after, isNot(contains('generate_image')));
    });

    test('new tools show as composer chips and survive a JSON round-trip', () {
      final o = ChatOptions()..tools.add('video_generation');
      expect(o.activeChips, containsAll(['Video', 'Ask me', 'Tasks', 'Chat search', 'Skills', 'Images']));
      final back = ChatOptions.fromJson(o.toJson());
      expect(back.tools, containsAll(['video_generation', 'skills', 'task_list', 'ask_user', 'chat_history']));
      expect(back.activeChips, o.activeChips);
    });

    testWidgets('sheet lists the new tools and a Manage MCP servers button', (tester) async {
      tester.view.physicalSize = const Size(440, 1500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _FakeApi([
        {'id': 's1', 'display_name': 'Unsloth Docs'},
        {'id': 's2', 'display_name': 'BrowserOS', 'probe_error': 'Nothing answered', 'is_enabled': true},
      ]);
      final app = AppState()..api = api;
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    await showChatToolsSheet(ctx, initial: ChatOptions(), api: api);
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final scrollable = find.byType(Scrollable).last;
      for (final label in ['Video generation', 'Ask me questions', 'Task list', 'Chat history search', 'Studio skills']) {
        expect(find.text(label), findsOneWidget, reason: '$label tile missing');
      }
      // A failing MCP server is flagged in its chip.
      await tester.scrollUntilVisible(find.text('Manage MCP servers'), 250, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(find.text('Manage MCP servers'), findsOneWidget);
      expect(find.byIcon(Icons.hub_outlined), findsOneWidget);
    });
  });
}
