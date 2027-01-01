// Temporary visual-check entrypoint for the GenUI renderer.
// Run: flutter run -d <device> -t lib/genui_demo_main.dart
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'widgets/genui.dart';

const _sample = '''
Here is the year at a glance, with the visuals:

```genui
{
  "title": "Bitcoin · 2026",
  "subtitle": "365 daily candles from Kraken",
  "sections": [
    {"type": "stats", "items": [
      {"label": "Close", "value": "\$49,331", "delta": "-44.4%"},
      {"label": "High", "value": "\$96,899", "delta": "+12.1%"},
      {"label": "Low", "value": "\$43,042"}
    ]},
    {"type": "chart", "kind": "area", "title": "Daily close", "labels": ["Jan", "Jun", "Dec"],
     "values": [87732, 61200, 70400, 54800, 60400, 49331], "unit": "\$"},
    {"type": "chart", "kind": "bar", "title": "Volume by quarter",
     "labels": ["Q1", "Q2", "Q3", "Q4"],
     "series": [{"name": "Spot", "values": [32, 41, 27, 38]}, {"name": "Futures", "values": [18, 22, 15, 19]}], "unit": "B"},
    {"type": "tabs", "tabs": [
      {"label": "Plan", "sections": [
        {"type": "steps", "items": [
          {"title": "Fetch candles", "detail": "Kraken OHLC", "status": "done"},
          {"title": "Build chart", "detail": "Rendering now", "status": "running"},
          {"title": "Report", "status": "pending"}
        ]},
        {"type": "checklist", "items": [
          {"text": "Data verified", "checked": true},
          {"text": "Chart annotated", "checked": false}
        ]}
      ]},
      {"label": "Numbers", "sections": [
        {"type": "table", "headers": ["Quarter", "Open", "Close", "Change"], "rows": [
          ["Q1", "87732", "72500", "-17.4%"],
          ["Q2", "72500", "60400", "-16.7%"],
          ["Q3", "60400", "64000", "+6.0%"],
          ["Q4", "64000", "49331", "-22.9%"]
        ]},
        {"type": "progress", "items": [
          {"label": "Drawdown from high", "value": 49, "max": 100, "unit": "%"},
          {"label": "Recovered", "value": 18, "max": 100, "unit": "%"}
        ]}
      ]},
      {"label": "Notes", "sections": [
        {"type": "callout", "tone": "warning", "title": "Watch the fees", "text": "Withdrawals were paused briefly."},
        {"type": "cards", "items": [
          {"title": "Largest drop", "text": "Nov 2 · -8.4%", "badge": "error", "tone": "error"},
          {"title": "Longest green streak", "text": "5 days in July", "badge": "success", "tone": "success"}
        ]},
        {"type": "timeline", "items": [
          {"time": "Jan 14", "title": "Cycle high", "text": "\$96,899"},
          {"time": "Dec 5", "title": "Cycle low", "text": "\$43,042"}
        ]}
      ]}
    ]},
    {"type": "keyvalue", "items": [
      {"key": "Source", "value": "Kraken daily API"},
      {"key": "Window", "value": "Jan 1 – Dec 31, 2026"}
    ]},
    {"type": "links", "items": [
      {"title": "Kraken market data", "url": "https://www.kraken.com/markets", "site": "kraken.com"},
      {"title": "Bitcoin whitepaper", "url": "https://bitcoin.org/bitcoin.pdf", "site": "bitcoin.org"}
    ]},
    {"type": "quote", "text": "Price is what you pay, value is what you get.", "by": "Warren Buffett"},
    {"type": "code", "language": "python", "code": "candles = get_ohlc('BTC/USD')\\nprint(len(candles))"},
    {"type": "chips", "items": ["Bitcoin", "Daily", "2026", "USD"]}
  ],
  "actions": [{"label": "Zoom into Q4", "prompt": "Break down Q4"}, {"label": "Open Kraken", "url": "https://www.kraken.com"}]
}
```

Trailing markdown after the card still renders normally.
''';

void main() {
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4DD59B),
          brightness: Brightness.dark,
        ),
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('GenUI showcase')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: GenUiRichText(
            data: _sample,
            styleSheet: MarkdownStyleSheet(p: const TextStyle(fontSize: 14.5, height: 1.55)),
          ),
        ),
      ),
    ),
  );
}
