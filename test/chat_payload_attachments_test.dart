import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/core/video_frames.dart';

/// Captures the `messages` payload the run actually sends to Studio.
class CaptureApi extends StudioApi {
  CaptureApi() : super('http://127.0.0.1:1', 't');
  List<Map<String, dynamic>>? lastMessages;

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
    lastMessages = messages;
    return Stream.fromIterable(const [MapEntry('text', 'ok')]);
  }

  @override
  Future<void> saveThread(ChatThread t) async {}

  @override
  Future<void> syncMessages(String threadId, List<ChatMessage> msgs,
      {List<String> deletedIds = const [], bool pruneMissing = false}) async {}

  @override
  Future<List<ModelInfo>> models() async => const [];

  @override
  Future<List<StudioProvider>> providers() async => const [];

  @override
  Future<List<ChatMessage>> messages(String threadId) async => const [];

  @override
  Future<List<ChatThread>> threads() async => const [];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => {};
}

ChatThread _thread() =>
    ChatThread(id: '__LOCALID_att1', title: 'Attach', modelId: 'muse', createdAt: 1, updatedAt: 1);

Future<List<Map<String, dynamic>>> _runWith(ChatMessage userMsg, {ExternalModel? external}) async {
  final api = CaptureApi();
  final app = AppState();
  final msgs = [
    userMsg,
    ChatMessage(id: 'a1', role: 'assistant', parts: [], streaming: true),
  ];
  final run = app.runs.start(
    app: app,
    api: api,
    thread: _thread(),
    messages: msgs,
    opts: ChatOptions(),
    assistant: msgs.last,
    external: external,
  );
  expect(run, isNotNull);
  for (var i = 0; i < 200 && app.runs.isWorking('__LOCALID_att1'); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return api.lastMessages!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a text file attached to the prompt is sent to the model', () async {
    final sent = await _runWith(ChatMessage(
      id: 'u1',
      role: 'user',
      parts: [
        ChatPart('text', "What's this"),
        ChatPart('document', '# Commandments\n1. Ship it', name: 'COMMANDMENTS.md', mime: 'text/markdown', sizeBytes: 15 * 1024),
      ],
    ));
    final last = sent.last;
    expect(last['role'], 'user');
    final content = last['content'] as List;
    expect(content.length, 2);
    expect((content[0] as Map)['text'], "What's this");
    final filePart = content[1] as Map;
    expect(filePart['text'], contains('[Attached file: COMMANDMENTS.md]'));
    expect(filePart['text'], contains('Ship it'));
  });

  test('an image attachment is sent as an image_url part, even with no text', () async {
    final dataUrl = 'data:image/jpeg;base64,${'A' * 100}';
    final sent = await _runWith(ChatMessage(
      id: 'u1',
      role: 'user',
      parts: [ChatPart('image_url', dataUrl, name: 'flower.jpeg', mime: 'image/jpeg', sizeBytes: 75)],
    ));
    final content = sent.last['content'] as List;
    expect(content.length, 1);
    final part = content.first as Map;
    expect(part['type'], 'image_url');
    expect((part['image_url'] as Map)['url'], dataUrl);
  });

  test('plain text messages still go out as a simple string', () async {
    final sent = await _runWith(ChatMessage(
      id: 'u1',
      role: 'user',
      parts: [ChatPart('text', 'hello')],
    ));
    expect(sent.last['content'], 'hello');
  });


  test('a video sent to a provider-served model travels as frames, not a rejected video_url part', () async {
    final prev = videoFrameExtractor;
    addTearDown(() => videoFrameExtractor = prev);
    videoFrameExtractor = (bytes, {String? mime, String? name}) async => VideoFrames(
          [Uint8List.fromList([1, 2, 3]), Uint8List.fromList([4, 5, 6])],
          const Duration(seconds: 6),
        );

    final video = ChatPart(
      'video_url',
      'data:video/mp4;base64,${'B' * 64}',
      name: 'clip.mp4',
      mime: 'video/mp4',
      sizeBytes: 48,
    );
    final sent = await _runWith(
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'Summarize this video'), video]),
      external: const ExternalModel(
        providerId: 'p1',
        providerType: 'custom',
        providerName: 'LM Studio',
        providerBaseUrl: 'http://127.0.0.1:1234/v1',
        model: 'muse-glimmer-1.5-30b-splash',
      ),
    );
    final content = sent.last['content'] as List;
    expect(content.any((p) => (p as Map)['type'] == 'video_url'), isFalse);
    final note = content.firstWhere(
        (p) => (p as Map)['type'] == 'text' && (p['text'] as String).startsWith('[Video:')) as Map;
    expect(note['text'], contains('[Video: clip.mp4'));
    expect(note['text'], contains('2 frames sampled'));
    expect(note['text'], contains('6.0s'));
    final imgs = content.where((p) => (p as Map)['type'] == 'image_url').toList();
    expect(imgs.length, 2);
    expect(((imgs.first as Map)['image_url'] as Map)['url'], startsWith('data:image/jpeg;base64,'));
  });

  test('a video sent to a local Studio model keeps its video_url part', () async {
    final prev = videoFrameExtractor;
    addTearDown(() => videoFrameExtractor = prev);
    var called = false;
    videoFrameExtractor = (bytes, {String? mime, String? name}) async {
      called = true;
      return null;
    };
    final video = ChatPart(
      'video_url',
      'data:video/mp4;base64,${'B' * 16}',
      name: 'clip.mp4',
      mime: 'video/mp4',
      sizeBytes: 12,
    );
    final sent = await _runWith(ChatMessage(id: 'u1', role: 'user', parts: [video]));
    final content = sent.last['content'] as List;
    expect((content.first as Map)['type'], 'video_url');
    expect(called, isFalse);
  });

  test('an undecodable video degrades to a text note instead of a 400', () async {
    final prev = videoFrameExtractor;
    addTearDown(() => videoFrameExtractor = prev);
    videoFrameExtractor = (bytes, {String? mime, String? name}) async => null;
    final video = ChatPart(
      'video_url',
      'data:video/mp4;base64,${'B' * 16}',
      name: 'clip.mp4',
      mime: 'video/mp4',
      sizeBytes: 12,
    );
    final sent = await _runWith(
      ChatMessage(id: 'u1', role: 'user', parts: [ChatPart('text', 'watch this'), video]),
      external: const ExternalModel(
        providerId: 'p1',
        providerType: 'custom',
        providerName: 'LM Studio',
        providerBaseUrl: 'http://127.0.0.1:1234/v1',
        model: 'muse-glimmer-1.5-30b-splash',
      ),
    );
    final content = sent.last['content'] as List;
    expect(content.any((p) => (p as Map)['type'] == 'video_url'), isFalse);
    final note = content.last as Map;
    expect(note['type'], 'text');
    expect(note['text'], contains('could not be decoded'));
  });
}
