import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/widgets/genui.dart';
import 'package:unsloth_studio/widgets/genui_interactive.dart';

Widget _host(Map spec, {ValueChanged<String>? onPrompt}) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: GenUiCard(rawJson: jsonEncode(spec), onPrompt: onPrompt),
        ),
      ),
    );

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('expression evaluator handles arithmetic, parens, pow and variables', () {
    expect(evalGenUiExpr('amount * 2', {'amount': 100}), 200);
    expect(evalGenUiExpr('(a + b) * 3 - 1', {'a': 2, 'b': 3}), 14);
    expect(evalGenUiExpr('pow(2, 10)', {}), 1024);
    expect(evalGenUiExpr('max(1, 7) + min(4, 2)', {}), 9);
    expect(evalGenUiExpr('1 / 0', {}), isNull);
    expect(evalGenUiExpr('nope + 1', {}), isNull);
    expect(evalGenUiExpr('((', {}), isNull);
  });

  test('prompt teaches the interactive block types', () {
    for (final k in ['quiz', 'flashcards', 'poll', 'slider', 'form', 'accordion', 'diff', 'imagegrid', 'carousel', 'heatmap', 'pie|donut']) {
      expect(genUiSystemPrompt.contains(k), isTrue, reason: 'missing $k in genUiSystemPrompt');
    }
  });

  testWidgets('checklist ticks and persists across a rebuild', (tester) async {
    final spec = {
      'sections': [
        {
          'type': 'checklist',
          'items': [
            {'text': 'Fetched', 'checked': true},
            {'text': 'Chart', 'checked': false},
          ],
        }
      ],
    };
    await tester.pumpWidget(_host(spec));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2 done'), findsOneWidget);

    await _tapText(tester, 'Chart');
    expect(find.text('2 / 2 done'), findsOneWidget);

    // A fresh widget tree (new chat open) restores the ticks from disk.
    await tester.pumpWidget(_host(spec, onPrompt: (_) {}));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2 done'), findsOneWidget);
  });

  testWidgets('table sorts when a header is tapped', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'table',
          'headers': ['Coin', 'Price'],
          'rows': [
            ['BTC', '60000'],
            ['ETH', '3000'],
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Price');
    final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).whereType<String>().toList();
    // Descending numeric first: BTC (60000) before ETH (3000).
    expect(texts.indexOf('BTC') < texts.indexOf('ETH'), isTrue);

    await _tapText(tester, 'Price');
    final asc = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).whereType<String>().toList();
    expect(asc.indexOf('ETH') < asc.indexOf('BTC'), isTrue);
  });

  testWidgets('line chart shows a readout when tapped', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'chart',
          'kind': 'line',
          'title': 'Price',
          'labels': ['Jan', 'Jun', 'Dec'],
          'values': [87732, 70000, 49331],
          'unit': '\$',
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.textContaining('high'), findsOneWidget);
    final paint = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is GenUiChartPainter);
    final box = tester.renderObject<RenderBox>(paint);
    final topLeft = tester.getTopLeft(paint);
    await tester.tapAt(topLeft + Offset(box.size.width / 2, box.size.height / 2));
    await tester.pump();
    expect(find.textContaining('70000'), findsOneWidget);
    expect(find.textContaining('Tap or drag'), findsNothing);
  });

  testWidgets('pie chart renders a legend with percentages', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'chart',
          'kind': 'pie',
          'values': [60, 40],
          'labels': ['BTC', 'ETH'],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.textContaining('BTC · 60 (60%)'), findsOneWidget);
    expect(find.textContaining('ETH · 40 (40%)'), findsOneWidget);
  });

  testWidgets('quiz marks answers and counts correct ones', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'quiz',
          'questions': [
            {
              'q': 'Capital of France?',
              'options': ['Lyon', 'Paris', 'Nice'],
              'answer': 1,
              'explain': 'Paris is the capital.',
            }
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 answered · 0 correct'), findsOneWidget);
    await _tapText(tester, 'Lyon');
    expect(find.text('1 of 1 answered · 0 correct'), findsOneWidget);
    expect(find.text('Paris is the capital.'), findsOneWidget);
    // Locked after the first pick.
    await _tapText(tester, 'Paris');
    expect(find.text('1 of 1 answered · 0 correct'), findsOneWidget);
  });

  testWidgets('flashcards flip and paginate', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'flashcards',
          'cards': [
            {'front': 'mitochondria', 'back': 'powerhouse of the cell'},
            {'front': 'osmosis', 'back': 'water across a membrane'},
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('Card 1 of 2'), findsOneWidget);
    expect(find.text('mitochondria'), findsOneWidget);
    await _tapText(tester, 'mitochondria');
    expect(find.text('powerhouse of the cell'), findsOneWidget);
    await _tapText(tester, 'Next');
    expect(find.text('Card 2 of 2'), findsOneWidget);
    expect(find.text('osmosis'), findsOneWidget);
    await tester.tap(find.text('Prev'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1 of 2'), findsOneWidget);
  });

  testWidgets('poll sends the chosen option as a prompt', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'poll',
          'question': 'Which coin?',
          'options': ['BTC', 'ETH'],
          'send': 'Go with',
        }
      ],
    }, onPrompt: sent.add));
    await tester.pumpAndSettle();
    await _tapText(tester, 'ETH');
    await tester.tap(find.text('Send choice'));
    await tester.pumpAndSettle();
    expect(sent, ['Go with ETH']);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
  });

  testWidgets('slider calculator recomputes a live expression', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'slider',
          'title': 'Doubler',
          'inputs': [
            {'key': 'amount', 'label': 'Amount', 'min': 0, 'max': 100, 'step': 1, 'value': 40},
          ],
          'outputs': [
            {'label': 'Total', 'expr': 'amount * 2', 'unit': 'x'},
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('80 x'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    await tester.drag(find.byType(Slider), const Offset(800, 0));
    await tester.pumpAndSettle();
    expect(find.text('80 x'), findsNothing);
    expect(find.text('100'), findsOneWidget); // slider value readout at max
    expect(find.text('200 x'), findsOneWidget);
  });

  testWidgets('form composes a templated prompt from its fields', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'form',
          'title': 'Plan a trip',
          'fields': [
            {'name': 'city', 'label': 'City', 'type': 'text', 'required': true},
            {
              'name': 'budget',
              'label': 'Budget',
              'type': 'select',
              'options': ['Low', 'Medium', 'High']
            },
            {'name': 'pets', 'label': 'Bring pets', 'type': 'toggle'},
          ],
          'prompt': 'Plan a trip to {{city}} on a {{budget}} budget (pets: {{pets}}).',
        }
      ],
    }, onPrompt: sent.add));
    await tester.pumpAndSettle();
    // Required field blocks an empty submit.
    await tester.tap(find.text('Send answers'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(find.text('City is required'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Lisbon');
    await _tapText(tester, 'High');
    await tester.tap(find.text('Send answers'));
    await tester.pumpAndSettle();
    expect(sent, ['Plan a trip to Lisbon on a High budget (pets: no).']);
    expect(find.text('Sent'), findsOneWidget);

    await _tapText(tester, 'Edit again');
    expect(find.text('Send answers'), findsOneWidget);
  });

  testWidgets('accordion expands and collapses a section', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'accordion',
          'items': [
            {'title': 'Why?', 'text': 'Because it matters.'},
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('Because it matters.'), findsNothing);
    await _tapText(tester, 'Why?');
    await tester.pumpAndSettle();
    expect(find.text('Because it matters.'), findsOneWidget);
    await _tapText(tester, 'Why?');
    await tester.pumpAndSettle();
    expect(find.text('Because it matters.'), findsNothing);
  });

  testWidgets('accordion expands nested sections as real blocks', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'accordion',
          'items': [
            {
              'title': 'Details',
              'sections': [
                {'type': 'list', 'items': ['alpha', 'beta']},
                {'type': 'callout', 'tone': 'info', 'text': 'Nested note'},
              ],
            }
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsNothing);
    await _tapText(tester, 'Details');
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('Nested note'), findsOneWidget);
  });

  test('line diff marks added and removed lines', () {
    final rows = simpleLineDiff('a\nb\nc', 'a\nx\nc');
    expect(rows.map((r) => '${r.$1}${r.$2}').toList(), [' a', '-b', '+x', ' c']);
  });

  testWidgets('diff block shows +/- counts and the filename', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'diff',
          'filename': 'app.py',
          'before': 'print(1)',
          'after': 'print(2)',
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('app.py'), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('-1'), findsOneWidget);
    expect(find.text('print(2)'), findsOneWidget);
  });

  testWidgets('carousel pages to the next card', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'carousel',
          'items': [
            {'title': 'Slide one', 'text': 'first'},
            {'title': 'Slide two', 'text': 'second'},
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('Slide one'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_right_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Slide two'), findsOneWidget);
  });

  testWidgets('heatmap summarises totals and active days', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'heatmap',
          'items': [
            {'date': '2026-01-01', 'value': 3},
            {'date': '2026-01-02', 'value': 2},
          ],
        }
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('5 total'), findsOneWidget);
    expect(find.text('2 active days'), findsOneWidget);
  });

  testWidgets('long code collapses behind Show all', (tester) async {
    final code = List.generate(40, (i) => 'line $i').join('\n');
    await tester.pumpWidget(_host({
      'sections': [
        {'type': 'code', 'language': 'python', 'code': code}
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('Show all'), findsOneWidget);
    expect(find.text('40 lines'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
  });

  testWidgets('cards and chips send their prompt back', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(_host({
      'sections': [
        {
          'type': 'cards',
          'items': [
            {'title': 'Dive deeper', 'text': 'more detail', 'prompt': 'Explain deeper', 'cta': 'Ask'},
          ],
        },
        {
          'type': 'chips',
          'followup': true,
          'items': ['Compare to ETH', {'label': 'Show risk', 'prompt': 'List the risks'}],
        },
      ],
    }, onPrompt: sent.add));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Dive deeper');
    await _tapText(tester, 'Show risk');
    await tester.tap(find.text('Compare to ETH'));
    await tester.pumpAndSettle();
    expect(sent, ['Explain deeper', 'List the risks', 'Compare to ETH']);
  });

  testWidgets('image opens a zoom sheet with a copy-link action', (tester) async {
    await tester.pumpWidget(_host({
      'sections': [
        {'type': 'image', 'url': 'https://example.com/pic.png', 'caption': 'A chart'}
      ],
    }));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.text('Copy image link'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });
}
