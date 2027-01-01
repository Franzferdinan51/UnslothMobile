import 'dart:convert';

/// System-prompt snippet that teaches a model the ```genui block schema.
/// Extends the Hermes GenUI / lm-mini-chat block set (stats, progress, list,
/// chips, callout, keyvalue, table, actions) with charts, tabs, cards, steps,
/// checklists, timelines, links, quotes, images and code — all rendered natively.
const String genUiSystemPrompt =
    'When a visual summary helps, you may include a fenced code block tagged '
    'genui containing one JSON object (no markdown inside values):\n'
    '```genui\n'
    '{"title":"...","subtitle":"...","sections":[ ... ],"actions":[{"label":"...","prompt":"..."},{"label":"Open ...","url":"https://..."}]}\n'
    '```\n'
    'Section objects (each has "type"):\n'
    '- {"type":"stats","items":[{"label":"...","value":"...","delta":"+2%"}]}\n'
    '- {"type":"progress","items":[{"label":"...","value":72,"max":100,"unit":"%"}]}\n'
    '- {"type":"chart","kind":"bar|line|area|pie|donut","title":"...","labels":["Jan","Feb"],"values":[1,2,3],"unit":"\$"} '
    '— multi-series: "series":[{"name":"A","values":[..]},{"name":"B","values":[..]}]\n'
    '- {"type":"table","headers":["A","B"],"rows":[["1","2"],["3","4"]]} (tap a header to sort)\n'
    '- {"type":"list","title":"...","items":["..."]}\n'
    '- {"type":"checklist","items":[{"text":"...","checked":true}]} (the user can tick items; ticks are saved on the device)\n'
    '- {"type":"quiz","questions":[{"q":"...","options":["A","B","C"],"answer":0,"explain":"..."}]} '
    '— or {"type":"flashcards","cards":[{"front":"...","back":"..."}]} for a flip-card deck\n'
    '- {"type":"poll","question":"...","options":["A","B"],"multi":false,"send":"Go with"} '
    '— the user picks and the choice is sent back as a message\n'
    '- {"type":"slider","title":"...","unit":"\$","inputs":[{"key":"amount","label":"Amount","min":0,"max":100000,"step":500,"value":20000},{"key":"rate","label":"Rate %","min":0,"max":15,"step":0.1,"value":6}], '
    '"outputs":[{"label":"Monthly","expr":"amount * (rate/1200) / (1 - pow(1 + rate/1200, -30*12))","unit":"\$"}]} '
    '— a live what-if calculator: inputs are sliders, outputs take expr (+, -, *, /, ^, pow, sqrt, abs, min, max, round) or a fixed value\n'
    '- {"type":"form","title":"...","fields":[{"name":"goal","label":"Goal","type":"text|textarea|select|toggle|slider","options":["A","B"],"required":true}], '
    '"submit":"Send","prompt":"Using goal {{goal}} and budget {{budget}}, ..."} — answers are composed into one message\n'
    '- {"type":"accordion","items":[{"title":"...","text":"...","sections":[ ...nested sections... ]}]} — collapsible sections; use for long detail and FAQs\n'
    '- {"type":"steps","items":[{"title":"...","detail":"...","status":"done|running|pending|failed"}]}\n'
    '- {"type":"timeline","items":[{"time":"09:00","title":"...","text":"..."}]}\n'
    '- {"type":"cards","items":[{"title":"...","text":"...","badge":"...","tone":"info|success|warning|error"}]} '
    '— add "prompt" to make a card ask the next question, or "url" to open a link; "cta" sets the tap label\n'
    '- {"type":"keyvalue","items":[{"key":"...","value":"..."}]}\n'
    '- {"type":"callout","tone":"info|success|warning|error","title":"...","text":"..."}\n'
    '- {"type":"chips","items":["..."]} — set "followup":true or give items {"label":"...","prompt":"..."} so tapping a chip sends it as the next message\n'
    '- {"type":"links","items":[{"title":"...","url":"https://...","site":"..."}]}\n'
    '- {"type":"quote","text":"...","by":"..."}\n'
    '- {"type":"image","url":"https://...","caption":"..."} (tap to zoom)\n'
    '- {"type":"imagegrid","columns":2,"items":[{"url":"https://...","caption":"..."}]}\n'
    '- {"type":"carousel","items":[{"title":"...","text":"...","image":"https://...","prompt":"..."}]} — swipeable cards\n'
    '- {"type":"diff","filename":"a.py","before":"...","after":"..."} — red/green line diff of a change\n'
    '- {"type":"heatmap","items":[{"date":"2026-01-01","value":3}]} — activity calendar\n'
    '- {"type":"code","language":"python","code":"..."}\n'
    '- {"type":"tabs","tabs":[{"label":"...","sections":[ ...any section objects... ]}]}\n'
    'Numbers must be numbers (not strings) in chart values and progress values. '
    'To show a chart (prices, financial data, any trend), never draw it with code, '
    'HTML or an image file: get the numbers (use at most ~40 points — weekly or monthly '
    'for a year), then emit ONE ```genui chart section with "labels" and numeric '
    '"values" (or multi-"series"). Points may also be given as a list of objects '
    'with a date and a numeric field. '
    'Actions that open a website, profile, map, or file MUST use the "url" field '
    '(an http/https link); actions that ask the assistant to do something next use "prompt". '
    'Never put a URL in "prompt" and never ask the assistant to "view" something when the '
    'user clicked an action with a url. Prefer a block for comparisons, trends over time, '
    'metrics, plans, checklists and source lists; plain text is fine for simple replies '
    'and never wrap a one-line answer in a card. '
    'Use the interactive sections when the user would act or explore: a quiz or flashcards '
    'when they ask to be tested, a poll to let them choose, a slider/calculator for what-if '
    'numbers, a form when you need a few answers, a checklist for steps they will tick, '
    'tabs for side-by-side views and an accordion for long detail. Keep each block to at '
    'most ~6 items so it reads well on a phone, and never mix more than 4 sections in one card.';

/// One piece of an assistant message: markdown text, a GenUI block, or (while a
/// reply is still streaming) a not-yet-closed GenUI block placeholder.
class GenUiSegment {
  final String? markdown;
  final String? genUi;
  final bool pending;
  const GenUiSegment.markdown(this.markdown)
      : genUi = null,
        pending = false;
  const GenUiSegment.genUi(this.genUi)
      : markdown = null,
        pending = false;
  const GenUiSegment.pending()
      : markdown = null,
        genUi = null,
        pending = true;
  bool get isGenUi => genUi != null;
}

final RegExp _fenceOpen = RegExp(r'^(\s{0,3})(`{3,}|~{3,})\s*([^\s`]*)\s*$');

bool _isGenUiInfo(String info) => info == 'genui' || info == 'genui-json' || info == 'ui';

/// Splits [markdown] into markdown segments and ```genui fenced blocks.
/// An unterminated genui fence is dropped when the reply is finished, and
/// becomes a [GenUiSegment.pending] placeholder while [streaming] is true so
/// the chat shows "building a visual…" instead of raw JSON.
List<GenUiSegment> splitGenUi(String markdown, {bool streaming = false}) {
  final lines = const LineSplitter().convert(markdown.replaceAll('\r\n', '\n'));
  final out = <GenUiSegment>[];
  final buf = <String>[];
  String? fenceChar;
  int fenceLen = 0;

  void flush() {
    final t = buf.join('\n').trim();
    if (t.isNotEmpty) out.add(GenUiSegment.markdown(t));
    buf.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (fenceChar != null) {
      // Inside an ordinary code fence: look for its closing line.
      final closeRe = RegExp('^\\s*${RegExp.escape(fenceChar)}{$fenceLen,}\\s*\$');
      if (closeRe.hasMatch(line)) fenceChar = null;
      buf.add(line);
      i++;
      continue;
    }
    final m = _fenceOpen.firstMatch(line);
    if (m != null) {
      final fence = m.group(2)!;
      final info = (m.group(3) ?? '').toLowerCase();
      if (_isGenUiInfo(info)) {
        final closeRe = RegExp('^\\s*${RegExp.escape(fence[0])}{${fence.length},}\\s*\$');
        var end = i + 1;
        while (end < lines.length && !closeRe.hasMatch(lines[end])) {
          end++;
        }
        if (end >= lines.length) {
          // Still streaming — hide the partial JSON behind a placeholder.
          if (streaming) {
            flush();
            out.add(const GenUiSegment.pending());
          }
          i = lines.length;
          break;
        }
        flush();
        final body = lines.sublist(i + 1, end).join('\n').trim();
        if (body.isNotEmpty) out.add(GenUiSegment.genUi(body));
        i = end + 1;
        continue;
      }
      // Ordinary code fence.
      fenceChar = fence[0];
      fenceLen = fence.length;
      buf.add(line);
      i++;
      continue;
    }
    buf.add(line);
    i++;
  }
  flush();
  if (out.isEmpty) out.add(GenUiSegment.markdown(markdown));
  return out;
}

// ---------------------------------------------------------------------------
// Tolerant readers
// ---------------------------------------------------------------------------

String? gstr(Map m, String k) {
  final v = m[k];
  if (v == null) return null;
  if (v is String) return v;
  if (v is num) return v == v.truncate() ? '${v.toInt()}' : '$v';
  if (v is bool) return v ? 'true' : 'false';
  return null;
}

double? gnum(Map m, String k) => _asNum(m[k]);

double? _asNum(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) {
    final t = v.trim().replaceAll(',', '').replaceAll(RegExp(r'[$€£¥%\s]'), '');
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }
  return null;
}

const _yKeys = [
  'value', 'close', 'price', 'y', 'v', 'amount', 'usd', 'last', 'c', 'open',
  'rate', 'total', 'val', 'market_cap', 'volume',
];
const _xKeys = ['label', 'name', 'x', 'date', 'time', 't', 'day', 'month', 'year', 'timestamp'];

List<Map> gmaps(dynamic v) => v is List ? v.whereType<Map>().toList() : const <Map>[];

List<String> gstrings(dynamic v, {List<String> fallbackKeys = const []}) {
  if (v is List) {
    return [
      for (final e in v)
        if (e != null) '$e',
    ];
  }
  return const <String>[];
}

/// Reads a numeric series out of either a plain list or a list of maps with a
/// numeric field (e.g. {"label":"Jan","value":12}).
List<double> gvalues(dynamic v) {
  if (v is! List) return const <double>[];
  final out = <double>[];
  for (final e in v) {
    if (e is num) {
      out.add(e.toDouble());
    } else if (e is String) {
      final d = double.tryParse(e.replaceAll(RegExp(r'[^0-9eE+\-.]'), ''));
      if (d != null) out.add(d);
    } else if (e is Map) {
      double? d;
      for (final k in _yKeys) {
        d = _asNum(e[k]);
        if (d != null) break;
      }
      if (d == null) {
        // Any numeric field that is not the x label (e.g. {"month":"Jan","btc":88764}).
        for (final en in e.entries) {
          if (_xKeys.contains('${en.key}'.toLowerCase())) continue;
          d = _asNum(en.value);
          if (d != null) break;
        }
      }
      if (d != null) out.add(d);
    } else if (e is List && e.length >= 2) {
      // [x, y] pairs (y last).
      final d = _asNum(e.last);
      if (d != null) out.add(d);
    }
  }
  return out;
}

/// Reads x labels out of a list, a list of maps with label/name/x fields.
List<String> glabels(dynamic v) {
  if (v is! List) return const <String>[];
  final out = <String>[];
  for (final e in v) {
    if (e is Map) {
      dynamic s;
      for (final k in _xKeys) {
        if (e[k] != null) {
          s = e[k];
          break;
        }
      }
      out.add(s == null ? '' : '$s');
    } else if (e is List && e.isNotEmpty) {
      out.add('${e.first}');
    } else if (e != null) {
      out.add('$e');
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Tolerant GenUI JSON decoding
// ---------------------------------------------------------------------------

final RegExp _trailingComma = RegExp(r',(\s*[}\]])');

Map<String, dynamic>? decodeJsonTolerant(String source) {
  dynamic parsed;
  try {
    parsed = jsonDecode(source);
  } catch (_) {
    parsed = null;
  }
  if (parsed == null) {
    // Dig the outermost object/array out of surrounding prose.
    final firstObj = source.indexOf('{');
    final firstArr = source.indexOf('[');
    int start = -1;
    String? endCh;
    if (firstObj >= 0 && (firstArr < 0 || firstObj < firstArr)) {
      start = firstObj;
      endCh = '}';
    } else if (firstArr >= 0) {
      start = firstArr;
      endCh = ']';
    }
    if (start >= 0) {
      final end = source.lastIndexOf(endCh!);
      if (end > start) {
        final cut = source.substring(start, end + 1);
        try {
          parsed = jsonDecode(cut);
        } catch (_) {
          try {
            parsed = jsonDecode(cut.replaceAllMapped(_trailingComma, (m) => m.group(1) ?? ''));
          } catch (_) {}
        }
      }
    }
  }
  if (parsed == null) return null;

  if (parsed is List) {
    return {'sections': parsed.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()};
  }
  if (parsed is Map) {
    final m = Map<String, dynamic>.from(parsed);
    final hasSections = m['sections'] is List && (m['sections'] as List).isNotEmpty;
    if (hasSections) return m;
    // {"blocks":[...]} or {"cards":[...]} wrapper.
    for (final key in const ['blocks', 'items', 'children', 'components']) {
      if (m[key] is List) {
        final list = m[key] as List;
        if (list.isNotEmpty && list.every((e) => e is Map && (e['type'] ?? e['kind']) != null)) {
          final out = Map<String, dynamic>.from(m);
          out['sections'] = list;
          out.remove(key);
          return out;
        }
      }
    }
    // A single section given at the root: {"type":"chart", ...}.
    if (m['type'] != null) {
      return {
        if (m['title'] != null) 'title': m['title'],
        if (m['subtitle'] != null) 'subtitle': m['subtitle'],
        'sections': [m],
        if (m['actions'] != null) 'actions': m['actions'],
      };
    }
    // {"sections":[]} with only a title is still renderable.
    if (m.containsKey('sections') || m.containsKey('title') || m.containsKey('actions')) return m;
  }
  return null;
}
