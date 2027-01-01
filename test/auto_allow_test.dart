import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('always-allow list persists across launches and can be cleared', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState();
    await a.init();
    expect(a.autoAllowTools, isEmpty);

    await a.autoAllowTool('web_search');
    expect(a.autoAllowTools.contains('web_search'), isTrue);

    // A fresh instance (next app launch) reads the same list back.
    final b = AppState();
    await b.init();
    expect(b.autoAllowTools, contains('web_search'));

    await b.disallowTool('web_search');
    expect(b.autoAllowTools, isEmpty);

    await b.autoAllowTool('web_search');
    await b.autoAllowTool('python');
    await b.clearAutoAllow();
    expect(b.autoAllowTools, isEmpty);
  });
}
