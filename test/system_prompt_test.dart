import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/core/chat_options.dart';
import 'package:unsloth_studio/core/system_prompt.dart';
import 'package:unsloth_studio/widgets/genui_parse.dart';

void main() {
  test('default prompt carries the persona and the GenUI contract', () {
    expect(defaultSystemPrompt, contains('Unsloth Studio mobile app'));
    expect(defaultSystemPrompt, contains('Never invent facts'));
    expect(defaultSystemPrompt, contains('tagged genui'));
    expect(defaultSystemPrompt, contains('{"type":"chart"'));
    expect(promptHasGenUi(defaultSystemPrompt), isTrue);
  });

  test('a new chat starts with the default prompt', () {
    expect(ChatOptions().systemPrompt, defaultSystemPrompt);
    expect(ChatOptions().copy().systemPrompt, defaultSystemPrompt);
  });

  test('composeSystemPrompt: empty uses default, custom keeps GenUI, no duplication', () {
    expect(composeSystemPrompt(''), defaultSystemPrompt);
    expect(composeSystemPrompt('   '), defaultSystemPrompt);

    final custom = composeSystemPrompt('You are a pirate. Answer in one sentence.');
    expect(custom.startsWith('You are a pirate.'), isTrue);
    expect(promptHasGenUi(custom), isTrue);
    expect(custom.split(genUiSystemPrompt).length, 2);

    final withGenUi = 'Be terse.\n\n$genUiSystemPrompt';
    expect(composeSystemPrompt(withGenUi), withGenUi);

    expect(composeSystemPrompt(defaultSystemPrompt), defaultSystemPrompt);
  });

  test('GenUI prompt asks for cards on structured results and forbids fake urls', () {
    expect(genUiSystemPrompt, contains('Prefer a block for comparisons'));
    expect(genUiSystemPrompt, contains('"url"'));
  });
}
