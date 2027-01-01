import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/chat_store.dart';
import 'package:unsloth_studio/core/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ChatStore round-trips threads, messages, reasoning, tools and streaming flags', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ChatStore();

    final t = ChatThread(
      id: '__LOCALID_abc123',
      title: 'Write a very long poem about Ohio',
      modelId: 'external::p::muse-glimmer',
      createdAt: 1000,
      updatedAt: 2000,
    );
    final user = ChatMessage(
      id: 'u1',
      role: 'user',
      parts: [ChatPart('text', 'hello')],
      createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
    );
    final assistant = ChatMessage(
      id: 'a1',
      role: 'assistant',
      parts: [ChatPart('reasoning', 'thinking hard'), ChatPart('text', 'the answer')],
    );
    assistant.tools.add({'name': 'web_search', 'args': '{"q":"ohio"}', 'result': 'ok', 'running': false});
    final streaming = ChatMessage(id: 'a2', role: 'assistant', parts: [], streaming: true);

    await store.save(t, [user, assistant, streaming]);

    final threads = await store.threads();
    expect(threads, hasLength(1));
    expect(threads.first.id, t.id);
    expect(threads.first.title, t.title);
    expect(threads.first.modelId, t.modelId);
    expect(threads.first.messageCount, 2, reason: 'the in-flight streaming placeholder is not stored');

    final msgs = await store.messages(t.id);
    expect(msgs, hasLength(2));
    expect(msgs[0].role, 'user');
    expect(msgs[0].text, 'hello');
    expect(msgs[1].text, 'the answer');
    expect(msgs[1].reasoning, 'thinking hard');
    expect(msgs[1].tools.single['name'], 'web_search');
    expect(msgs[1].tools.single['result'], 'ok');

    // Meta edits survive without touching messages.
    t.title = 'Renamed';
    t.archived = true;
    await store.saveMeta(t);
    final again = await store.threads();
    expect(again.first.title, 'Renamed');
    expect(again.first.archived, isTrue);
    expect((await store.messages(t.id)).length, 2);

    await store.delete(t.id);
    expect(await store.threads(), isEmpty);
    expect(await store.messages(t.id), isEmpty);
  });
}
