import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/widgets/genui.dart';

const _allBlocks = '''
Here is the breakdown.

```genui
{
  "title": "Bitcoin year",
  "subtitle": "365 daily candles",
  "sections": [
    {"type": "stats", "items": [{"label": "Close", "value": "\$49,331", "delta": "-44.4%"}]},
    {"type": "progress", "items": [{"label": "Done", "value": 72, "max": 100, "unit": "%"}]},
    {"type": "chart", "kind": "line", "title": "Price", "labels": ["Jan", "Jun", "Dec"], "values": [87732, 70000, 49331], "unit": "\$"},
    {"type": "chart", "kind": "bar", "series": [{"name": "A", "values": [1, 2, 3]}, {"name": "B", "values": [3, 2, 1]}]},
    {"type": "table", "headers": ["Coin", "Price"], "rows": [["BTC", "49331"], ["ETH", "3000"]]},
    {"type": "list", "title": "Notes", "items": ["one", "two"]},
    {"type": "checklist", "items": [{"text": "Fetched", "checked": true}, {"text": "Chart", "checked": false}]},
    {"type": "steps", "items": [{"title": "Plan", "status": "done"}, {"title": "Build", "status": "running", "detail": "charting"}]},
    {"type": "timeline", "items": [{"time": "09:00", "title": "Start", "text": "began"}]},
    {"type": "cards", "items": [{"title": "Card A", "text": "first", "badge": "info"}]},
    {"type": "keyvalue", "items": [{"key": "Host", "value": "Mac Studio"}]},
    {"type": "callout", "tone": "warning", "title": "Heads up", "text": "Watch the fees"},
    {"type": "chips", "items": ["btc", "eth"]},
    {"type": "links", "items": [{"title": "Kraken", "url": "https://kraken.com"}]},
    {"type": "quote", "text": "Stay solvent", "by": "Duckets"},
    {"type": "code", "language": "python", "code": "print('hi')"},
    {"type": "tabs", "tabs": [{"label": "One", "sections": [{"type": "list", "items": ["inside tab"]}]}, {"label": "Two", "items": ["second tab"]}]}
  ],
  "actions": [{"label": "Ask more", "prompt": "Tell me more"}]
}
```

Trailing prose.
''';

void main() {
  test('splitGenUi keeps prose, code fences and genui blocks in order', () {
    final segs = splitGenUi(_allBlocks);
    expect(segs.length, 3);
    expect(segs[0].markdown, 'Here is the breakdown.');
    expect(segs[1].isGenUi, isTrue);
    expect(segs[2].markdown, 'Trailing prose.');
  });

  test('ordinary code fences are not mistaken for genui', () {
    const md = 'x\n```python\nprint(1)\n```\ny';
    final segs = splitGenUi(md, streaming: true);
    expect(segs.length, 1);
    expect(segs.single.isGenUi, isFalse);
    expect(segs.single.pending, isFalse);
    expect(segs.single.markdown, contains('print(1)'));
  });

  test('unterminated genui fence becomes a pending placeholder only while streaming', () {
    const md = 'Intro\n```genui\n{"title": "Half a';
    final live = splitGenUi(md, streaming: true);
    expect(live.length, 2);
    expect(live[0].markdown, 'Intro');
    expect(live[1].pending, isTrue);
    final done = splitGenUi(md);
    expect(done.length, 1);
    expect(done[0].pending, isFalse);
    expect(done[0].markdown, 'Intro');
  });

  test('decodeJsonTolerant wraps root arrays, blocks wrappers and single blocks', () {
    final arr = decodeJsonTolerant('[{"type":"list","items":["a"]}]');
    expect(arr, isNotNull);
    expect((arr!['sections'] as List).length, 1);

    final wrapped = decodeJsonTolerant('{"title":"T","blocks":[{"type":"list","items":["a"]}]}');
    expect(wrapped, isNotNull);
    expect(wrapped!['title'], 'T');
    expect((wrapped['sections'] as List).length, 1);

    final single = decodeJsonTolerant('{"type":"chart","values":[1,2,3]}');
    expect(single, isNotNull);
    expect((single!['sections'] as List).length, 1);
    expect((single['sections'] as List).first['type'], 'chart');

    final arrayValues = decodeJsonTolerant('{"type":"chart","kind":"bar","values":[1,2,3]}');
    expect(arrayValues, isNotNull);

    final prose = decodeJsonTolerant('Sure: {"title":"Hi","sections":[{"type":"list","items":["x"]},]} done');
    expect(prose, isNotNull);
    expect(prose!['title'], 'Hi');

    expect(decodeJsonTolerant('not json at all'), isNull);
  });

  testWidgets('GenUiCard renders every block type without errors', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GenUiCard(rawJson: jsonEncode(jsonDecode(
              RegExp(r'```genui\n([\s\S]*?)\n```').firstMatch(_allBlocks)!.group(1)!,
            ))),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Bitcoin year'), findsOneWidget);
    expect(find.text('Price'.toUpperCase()), findsOneWidget);
    expect(find.text('Kraken'), findsOneWidget);
    expect(find.text('Ask more'), findsOneWidget);
    expect(find.text('inside tab'), findsOneWidget);

    // Switch tabs.
    await tester.ensureVisible(find.text('Two'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    expect(find.text('second tab'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GenUiRichText shows the building placeholder while a block streams', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GenUiRichText(
            data: 'Working on it\n```genui\n{"title":"Part',
            streaming: true,
            styleSheet: MarkdownStyleSheet(p: const TextStyle(fontSize: 14)),
          ),
        ),
      ),
    );
    expect(find.text('Building a visual…'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed JSON degrades to an error tile instead of throwing', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: GenUiCard(rawJson: '{{{ nope')),
      ),
    );
    expect(find.text("Couldn't render this GenUI block"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
