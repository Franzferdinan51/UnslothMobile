// Temporary visual-check entrypoint for the GenUI renderer.
// Run: flutter run -d <device> -t lib/genui_demo_main.dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'widgets/genui.dart';

const _sample = r'''
Interactive GenUI showcase.

```genui
{
  "title": "Study session",
  "sections": [
    {"type": "flashcards", "cards": [
      {"front": "Mitochondria", "back": "The powerhouse of the cell"},
      {"front": "Osmosis", "back": "Water across a membrane"}
    ]},
    {"type": "quiz", "questions": [
      {"q": "Capital of France?", "options": ["Lyon", "Paris", "Nice"], "answer": 1, "explain": "Paris is the capital."}
    ]}
  ]
}
```

```genui
{
  "title": "Poll + choices",
  "sections": [
    {"type": "poll", "question": "Which coin should we watch?", "options": ["BTC", "ETH", "SOL"], "send": "Go with"},
    {"type": "chips", "followup": true, "items": ["Compare to ETH", {"label": "Show risks", "prompt": "List the risks"}]},
    {"type": "cards", "items": [{"title": "Dive deeper", "text": "more detail", "prompt": "Explain deeper", "cta": "Ask"}]}
  ]
}
```

```genui
{
  "title": "Mortgage calculator",
  "sections": [
    {"type": "slider", "unit": "$",
     "inputs": [
       {"key": "amount", "label": "Loan amount", "min": 50000, "max": 600000, "step": 10000, "value": 320000},
       {"key": "rate", "label": "Rate %", "min": 0, "max": 12, "step": 0.1, "value": 6.2},
       {"key": "years", "label": "Years", "min": 10, "max": 40, "step": 1, "value": 30}
     ],
     "outputs": [
       {"label": "Monthly", "expr": "amount * (rate/1200) / (1 - pow(1 + rate/1200, -years*12))"}
     ]}
  ]
}
```

```genui
{
  "title": "Plan a trip",
  "sections": [
    {"type": "form", "fields": [
      {"name": "city", "label": "City", "type": "text", "required": true, "placeholder": "Lisbon"},
      {"name": "budget", "label": "Budget", "type": "select", "options": ["Low", "Medium", "High"]},
      {"name": "pets", "label": "Bring pets", "type": "toggle"}
    ], "prompt": "Plan a trip to {{city}} on a {{budget}} budget (pets: {{pets}})."}
  ]
}
```

```genui
{
  "title": "Charts",
  "sections": [
    {"type": "chart", "kind": "line", "labels": ["Jan", "Jun", "Dec"], "values": [87732, 70000, 49331], "unit": "$"},
    {"type": "chart", "kind": "donut", "values": [60, 40], "labels": ["BTC", "ETH"]},
    {"type": "table", "headers": ["Coin", "Price"], "rows": [["BTC", "60000"], ["ETH", "3000"], ["SOL", "140"]]},
    {"type": "checklist", "items": [{"text": "Fetched", "checked": true}, {"text": "Verified"}]}
  ]
}
```

```genui
{
  "title": "More blocks",
  "sections": [
    {"type": "accordion", "items": [
      {"title": "Why binary search?", "text": "Each probe halves the range, so 1M items take about 20 steps."},
      {"title": "Complexity", "text": "O(log n) time, O(1) space."}
    ]},
    {"type": "diff", "filename": "binary.py", "before": "lo = 0\nhi = n", "after": "lo = 0\nhi = n - 1\nmid = (lo + hi) // 2"},
    {"type": "heatmap", "items": [
      {"date": "2026-01-01", "value": 3}, {"date": "2026-01-02", "value": 7}, {"date": "2026-01-03", "value": 1},
      {"date": "2026-01-05", "value": 5}, {"date": "2026-01-09", "value": 2}, {"date": "2026-01-12", "value": 8}
    ]},
    {"type": "carousel", "items": [
      {"title": "Slide one", "text": "Swipe for the next card", "prompt": "Tell me about slide one"},
      {"title": "Slide two", "text": "Tap to ask about this slide", "prompt": "Tell me about slide two"}
    ]},
    {"type": "code", "language": "python", "code": "def bs(a, x):\n    lo, hi = 0, len(a) - 1\n    while lo <= hi:\n        mid = (lo + hi) // 2\n        if a[mid] == x:\n            return mid\n        if a[mid] < x:\n            lo = mid + 1\n        else:\n            hi = mid - 1\n    return -1\nprint(bs([1,3,5,7], 5))\nprint('done')"}
  ]
}
```
''';

void main() => runApp(const DemoApp());

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4DD59B),
          brightness: Brightness.dark,
        ),
      ),
      home: const DemoHome(),
    );
  }
}

class DemoHome extends StatefulWidget {
  const DemoHome({super.key});

  @override
  State<DemoHome> createState() => _DemoHomeState();
}

class _DemoHomeState extends State<DemoHome> {
  String _last = '(nothing tapped yet)';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('GenUI showcase')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: const Color(0xFF1B3A2E),
            child: Text('last prompt: $_last', style: const TextStyle(fontSize: 12), maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: GenUiRichText(
                data: _sample,
                onPrompt: (p) => setState(() => _last = p),
                styleSheet: MarkdownStyleSheet(p: const TextStyle(fontSize: 14.5, height: 1.55)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Keeps dart:convert imported for quick spec edits.
String pretty(Object o) => const JsonEncoder.withIndent('  ').convert(o);
