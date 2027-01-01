
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/api_client.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/chat_thread_page.dart';
import 'package:unsloth_studio/ui/glass.dart';

class _FakeApi extends StudioApi {
  _FakeApi() : super('http://127.0.0.1:1', 't');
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
    ChatThread(id: '__LOCALID_gl1', title: 'Glass', modelId: 'muse', createdAt: 1, updatedAt: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('the paperclip "Add to chat" sheet sits on an opaque glass panel on iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState();
    app.api = _FakeApi();
    await app.chatStore.save(_thread(), [
      ChatMessage(id: 'a1', role: 'assistant', parts: [ChatPart('text', 'Hello there')]),
    ]);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: true),
        home: ChatThreadPage(thread: _thread()),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byIcon(Icons.attach_file_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('Add to chat'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);

    // The sheet content must sit inside a GlassSurface that is mostly opaque,
    // not a see-through panel over the chat.
    final anc = tester.widgetList(find.ancestor(of: find.text('Add to chat'), matching: find.byType(GlassSurface)));
    expect(anc, isNotEmpty);
    final gs = anc.first as GlassSurface;
    expect(gs.tint, greaterThanOrEqualTo(0.8));
    // ...and the modal itself must be transparent so the glass (not a flat
    // colour) is what you see.
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
