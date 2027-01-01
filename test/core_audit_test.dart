import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/core/models.dart';

void main() {
  test('parseContent preserves inline image_url parts from JSON string and list', () {
    final encoded = jsonEncode([
      {'type': 'text', 'text': 'What is in this photo?'},
      {'type': 'image_url', 'image_url': {'url': 'data:image/png;base64,AAAA'}},
    ]);
    for (final input in [encoded, jsonDecode(encoded)]) {
      final parts = ChatMessage.parseContent(input);
      expect(parts.length, 2);
      expect(parts[0].type, 'text');
      expect(parts[0].text, 'What is in this photo?');
      expect(parts[1].type, 'image_url');
      expect(parts[1].text, 'data:image/png;base64,AAAA');
    }
  });

  test('parseContent treats a plain JSON number list as plain text', () {
    final parts = ChatMessage.parseContent('[1, 2, 3]');
    expect(parts.length, 1);
    expect(parts.single.text, '[1, 2, 3]');
  });

  test('parseContent maps thinking parts and bare image maps', () {
    final parts = ChatMessage.parseContent([
      {'type': 'thinking', 'thinking': 'hmm'},
      {'type': 'image', 'url': 'https://example.com/cat.png'},
    ]);
    expect(parts[0].type, 'reasoning');
    expect(parts[0].text, 'hmm');
    expect(parts[1].type, 'image_url');
    expect(parts[1].text, 'https://example.com/cat.png');
  });

  test('toSyncJson round-trips images and attachments without wiping them', () {
    final m = ChatMessage.fromJson({
      'id': 'm1',
      'role': 'user',
      'content': jsonEncode([
        {'type': 'text', 'text': 'describe'},
        {'type': 'image_url', 'image_url': {'url': 'data:image/jpeg;base64,BBBB'}},
      ]),
      'attachments': [
        {'id': 'a1', 'name': 'photo.jpg', 'type': 'image'}
      ],
      'createdAt': 1700000000000,
    });
    final sync = m.toSyncJson('t1');
    expect(sync['attachments'], isNotNull);
    expect(sync['attachments'], hasLength(1));
    final content = jsonDecode(sync['content'] as String) as List;
    expect(content[1]['type'], 'image_url');
    expect(content[1]['image_url']['url'], 'data:image/jpeg;base64,BBBB');

    final round = ChatMessage.fromJson({...m.toSyncJson('t1'), 'content': content});
    expect(round.text, 'describe');
    expect(round.parts.where((p) => p.type == 'image_url'), hasLength(1));
    expect(round.attachments, hasLength(1));
  });

  test('inferenceContent emits OpenAI multimodal content for vision messages', () {
    final textOnly = ChatMessage(id: '1', role: 'user', parts: [ChatPart('text', 'hi')]);
    expect(textOnly.inferenceContent(), 'hi');

    final multi = ChatMessage(id: '2', role: 'user', parts: [
      ChatPart('text', 'look'),
      ChatPart('image_url', 'data:image/png;base64,CCCC'),
    ]);
    final payload = multi.inferenceContent() as List;
    expect(payload, hasLength(2));
    expect(payload[0]['type'], 'text');
    expect(payload[1]['image_url']['url'], 'data:image/png;base64,CCCC');
  });

  test('local archive strips huge inline base64 but keeps small images and attachments', () {
    final small = ChatMessage(id: 's', role: 'user', parts: [
      ChatPart('text', 'small'),
      ChatPart('image_url', 'data:image/png;base64,SMALL'),
    ]);
    final sRound = ChatMessage.fromLocalJson(small.toLocalJson());
    expect(sRound.parts.any((p) => p.text.contains('SMALL')), isTrue);

    final hugeUrl = 'data:image/png;base64,${'x' * 300000}';
    final big = ChatMessage(id: 'b', role: 'user', parts: [ChatPart('image_url', hugeUrl)], attachments: [
      {'id': 'a1', 'type': 'image'}
    ]);
    final jsonStr = jsonEncode(big.toLocalJson());
    expect(jsonStr.length, lessThan(5000));
    final bRound = ChatMessage.fromLocalJson(big.toLocalJson());
    expect(bRound.attachments, hasLength(1));
    expect(bRound.parts.single.type, 'image_url');
  });

  test('ChatThread.fromJson tolerates null optional fields and string ints', () {
    final t = ChatThread.fromJson({
      'id': 't1',
      'title': null,
      'modelId': 'external::p::m',
      'modelType': 'base',
      'modelGgufVariant': null,
      'pairId': null,
      'archived': false,
      'createdAt': '1700000000000',
      'updatedAt': null,
      'modifiedAt': 1700000005000,
    });
    expect(t.title, 'New Chat');
    expect(t.updatedAt, 1700000005000);
    expect(t.modelId, 'external::p::m');
  });
}
