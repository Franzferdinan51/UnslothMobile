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

  group('chart data shapes models actually emit', () {
    Future<void> pumpCard(WidgetTester tester, Map spec) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: GenUiCard(rawJson: jsonEncode(spec))),
        ),
      ));
    }

    testWidgets('points as objects with date + price', (tester) async {
      await pumpCard(tester, {
        'title': 'BTC',
        'sections': [
          {
            'type': 'chart',
            'kind': 'line',
            'series': [
              {
                'name': 'BTC/USD',
                'values': [
                  {'date': '2026-01-15', 'price': 96899},
                  {'date': '2026-06-01', 'price': 61200},
                  {'date': '2026-12-06', 'price': 43042},
                ],
              }
            ],
          }
        ],
      });
      expect(tester.takeException(), isNull);
      expect(find.textContaining('high'), findsOneWidget);
      expect(find.text('high 96899 · low 43042'), findsOneWidget);
      expect(find.text('01-15'), findsOneWidget);
    });

    testWidgets('values as point objects at the root with no labels', (tester) async {
      await pumpCard(tester, {
        'sections': [
          {
            'type': 'chart',
            'kind': 'area',
            'values': [
              {'date': '2026-01', 'close': '\$88,764'},
              {'date': '2026-06', 'close': '\$61,200'},
              {'date': '2026-12', 'close': '\$49,099'},
            ],
          }
        ],
      });
      expect(tester.takeException(), isNull);
      expect(find.text('high 88764 · low 49099'), findsOneWidget);
      expect(find.text('2026-01'), findsOneWidget);
    });

    testWidgets('data as a date -> price map', (tester) async {
      await pumpCard(tester, {
        'sections': [
          {
            'type': 'chart',
            'kind': 'bar',
            'data': {'Jan': 88764, 'Jun': 61200, 'Dec': 49099},
          }
        ],
      });
      expect(tester.takeException(), isNull);
      expect(find.text('high 88764 · low 49099'), findsOneWidget);
      expect(find.text('Jun'), findsOneWidget);
    });

    testWidgets('series given as a name -> values map', (tester) async {
      await pumpCard(tester, {
        'sections': [
          {
            'type': 'chart',
            'kind': 'line',
            'series': {
              'Spot': [1, 2, 3],
              'Futures': [3, 2, 1],
            },
          }
        ],
      });
      expect(tester.takeException(), isNull);
      expect(find.text('Spot'), findsOneWidget);
      expect(find.text('Futures'), findsOneWidget);
    });

    testWidgets('candlestick / stockchart types fall back to a line of closes', (tester) async {
      await pumpCard(tester, {
        'sections': [
          {
            'type': 'candlestick',
            'values': [
              {'date': '2026-01-01', 'open': 87000, 'high': 90000, 'low': 86000, 'close': 88764},
              {'date': '2026-01-02', 'open': 88764, 'high': 89000, 'low': 87000, 'close': 88100},
            ],
          }
        ],
      });
      expect(tester.takeException(), isNull);
      expect(find.text('high 88764 · low 88100'), findsOneWidget);
    });

    testWidgets('[[x, y], ...] pairs', (tester) async {
      await pumpCard(tester, {
        'sections': [
          {
            'type': 'chart',
            'values': [
              ['Jan', 10],
              ['Feb', 20],
              ['Mar', 15],
            ],
          }
        ],
      });
      expect(tester.takeException(), isNull);
      expect(find.text('high 20 · low 10'), findsOneWidget);
      expect(find.text('Jan'), findsOneWidget);
    });

    testWidgets('unknown section types are skipped without breaking the card', (tester) async {
      await pumpCard(tester, {
        'title': 'Mixed',
        'sections': [
          {'type': 'totally-unknown', 'foo': 1},
          {'type': 'list', 'items': ['still here']},
        ],
      });
      expect(tester.takeException(), isNull);
      expect(find.text('still here'), findsOneWidget);
    });
  });
}
