import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';

/// System-prompt snippet that teaches a model the ```genui block schema.
/// Mirrors the Hermes GenUI / lm-mini-chat block set: stats, progress, list,
/// chips, callout, keyvalue, table, plus actions (prompt or url).
const String genUiSystemPrompt =
    'When a visual summary helps, you may include a fenced code block tagged '
    'genui containing one JSON object (no markdown inside values):\n'
    '```genui\n'
    '{"title":"...","subtitle":"...","sections":['
    '{"type":"stats","items":[{"label":"...","value":"...","delta":"+2%"}]},'
    '{"type":"progress","items":[{"label":"...","value":72,"max":100,"unit":"%"}]},'
    '{"type":"list","title":"...","items":["..."]},'
    '{"type":"chips","items":["..."]},'
    '{"type":"callout","tone":"info|success|warning|error","title":"...","text":"..."},'
    '{"type":"keyvalue","items":[{"key":"...","value":"..."}]},'
    '{"type":"table","headers":["A","B"],"rows":[["1","2"]]}'
    '],"actions":[{"label":"...","prompt":"..."},'
    '{"label":"Open ...","url":"https://..."}]}\n'
    '```\n'
    'Actions that open a website, profile, map, or file MUST use the '
    '"url" field (an http/https link); actions that ask the assistant to do '
    'something next use "prompt". Never put a URL in "prompt" and never ask '
    'the assistant to "view" something when the user clicked an action with '
    'a url. Use it only when it clearly improves the answer; plain text is '
    'fine for simple replies.';

/// One piece of an assistant message: markdown text or a GenUI block.
class GenUiSegment {
  final String? markdown;
  final String? genUi;
  const GenUiSegment.markdown(this.markdown) : genUi = null;
  const GenUiSegment.genUi(this.genUi) : markdown = null;
  bool get isGenUi => genUi != null;
}

final RegExp _fenceOpen = RegExp(r'^(\s{0,3})(`{3,}|~{3,})\s*([^\s`]*)\s*$');

/// Splits [markdown] into markdown segments and ```genui fenced blocks.
/// An unterminated genui fence (still streaming) is dropped rather than shown
/// as raw JSON.
List<GenUiSegment> splitGenUi(String markdown) {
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
      if (info == 'genui' || info == 'genui-json') {
        final closeRe = RegExp('^\\s*${RegExp.escape(fence[0])}{${fence.length},}\\s*\$');
        var end = i + 1;
        while (end < lines.length && !closeRe.hasMatch(lines[end])) {
          end++;
        }
        if (end >= lines.length) {
          // Still streaming — hide the partial JSON.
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

/// Renders an assistant message: markdown text (with rich code blocks that
/// have a copy button) and native GenUI cards for ```genui blocks.
class GenUiRichText extends StatelessWidget {
  final String data;
  final bool selectable;
  final MarkdownStyleSheet styleSheet;
  final ValueChanged<String>? onPrompt;

  const GenUiRichText({
    super.key,
    required this.data,
    this.selectable = true,
    required this.styleSheet,
    this.onPrompt,
  });

  @override
  Widget build(BuildContext context) {
    final segs = splitGenUi(data);
    if (segs.length == 1 && !segs.first.isGenUi) {
      return MarkdownBody(
        data: segs.first.markdown ?? data,
        selectable: selectable,
        styleSheet: styleSheet,
        builders: {'code': _CodeBlockBuilder()},
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < segs.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == segs.length - 1 ? 0 : 6),
            child: segs[i].isGenUi
                ? GenUiCard(rawJson: segs[i].genUi!, onPrompt: onPrompt)
                : MarkdownBody(
                    data: segs[i].markdown!,
                    selectable: selectable,
                    styleSheet: styleSheet,
                    builders: {'code': _CodeBlockBuilder()},
                  ),
          ),
      ],
    );
  }
}

/// Fenced code blocks get a header bar with the language and a copy button.
class _CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    dynamic element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = (element.attributes['class'] as String?)?.replaceFirst('language-', '') ?? '';
    final text = (element.textContent as String).replaceAll(RegExp(r'\n+$'), '');
    if (text.trim().isEmpty) return const SizedBox.shrink();
    final scheme = context.colors;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    code.isEmpty ? 'code' : code,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.copy_rounded, size: 13, color: scheme.onSurface.withValues(alpha: 0.6)),
                        const SizedBox(width: 4),
                        Text(
                          'Copy',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.6)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: SizedBox(
              width: double.infinity,
              child: SelectableText(
                text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// GenUI card
// ---------------------------------------------------------------------------

String? _str(Map m, String k) {
  final v = m[k];
  if (v == null) return null;
  if (v is String) return v;
  if (v is num) return v == v.truncate() ? '${v.toInt()}' : '$v';
  if (v is bool) return v ? 'true' : 'false';
  return null;
}

double? _num(Map m, String k) {
  final v = m[k];
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

List<Map> _maps(dynamic v) => v is List ? v.whereType<Map>().toList() : const <Map>[];

class GenUiCard extends StatelessWidget {
  final String rawJson;
  final ValueChanged<String>? onPrompt;

  const GenUiCard({super.key, required this.rawJson, this.onPrompt});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    Map<String, dynamic>? spec;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) spec = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    if (spec == null) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 18, color: scheme.onSurface.withValues(alpha: 0.55)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                "Couldn't render this GenUI block",
                style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.6)),
              ),
            ),
          ],
        ),
      );
    }

    final title = _str(spec, 'title');
    final subtitle = _str(spec, 'subtitle');
    final sections = _maps(spec['sections']);
    final actions = _maps(spec['actions']);

    final children = <Widget>[];
    if ((title ?? '').isNotEmpty) {
      children.add(Text(title!, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, letterSpacing: -0.2)));
    }
    if ((subtitle ?? '').isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          subtitle!,
          style: TextStyle(fontSize: 12.5, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.6)),
        ),
      ));
    }
    for (final s in sections) {
      final w = _section(context, s);
      if (w != null) {
        children.add(Padding(padding: const EdgeInsets.only(top: 10), child: w));
      }
    }
    if (actions.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final a in actions)
              _action(context, a),
          ],
        ),
      ));
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: context.isDark ? 0.25 : 0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  Widget _action(BuildContext context, Map a) {
    final scheme = context.colors;
    final label = _str(a, 'label') ?? 'Action';
    final url = _str(a, 'url');
    final prompt = _str(a, 'prompt');
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: () async {
        if (url != null && url.isNotEmpty) {
          final uri = Uri.tryParse(url);
          if (uri != null) {
            try {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            } catch (_) {
              await Clipboard.setData(ClipboardData(text: url));
            }
          }
        } else if (prompt != null && prompt.isNotEmpty) {
          onPrompt?.call(prompt);
        }
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            url != null && url.isNotEmpty ? Icons.open_in_new_rounded : Icons.arrow_forward_rounded,
            size: 14,
            color: scheme.primary,
          ),
          const SizedBox(width: 6),
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }

  Widget? _section(BuildContext context, Map s) {
    switch (_str(s, 'type')) {
      case 'stats':
        return _stats(context, s);
      case 'progress':
        return _progress(context, s);
      case 'list':
        return _list(context, s);
      case 'chips':
        return _chips(context, s);
      case 'callout':
        return _callout(context, s);
      case 'keyvalue':
        return _kv(context, s);
      case 'table':
        return _table(context, s);
      default:
        return null;
    }
  }

  Widget _stats(BuildContext context, Map s) {
    final scheme = context.colors;
    final items = _maps(s['items']);
    if (items.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final it in items)
          Container(
            constraints: const BoxConstraints(minWidth: 96),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.primary.withValues(alpha: 0.18)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  (_str(it, 'label') ?? '').toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _str(it, 'value') ?? '—',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.3),
                ),
                if ((_str(it, 'delta') ?? '').isNotEmpty)
                  Text(
                    _str(it, 'delta')!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: (_str(it, 'delta')!.trim().startsWith('-'))
                          ? StudioColors.danger
                          : StudioColors.success,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _progress(BuildContext context, Map s) {
    final scheme = context.colors;
    final items = _maps(s['items']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final it in items) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  _str(it, 'label') ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${_str(it, 'value') ?? ''}${_str(it, 'unit') ?? ''}',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: (() {
                final v = _num(it, 'value') ?? 0;
                final max = _num(it, 'max') ?? 100;
                if (max <= 0) return 0.0;
                return (v / max).clamp(0.0, 1.0);
              })(),
              minHeight: 8,
              backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
              valueColor: AlwaysStoppedAnimation<Color>(scheme.primary),
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _list(BuildContext context, Map s) {
    final scheme = context.colors;
    final title = _str(s, 'title');
    final items = (s['items'] is List) ? (s['items'] as List) : const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if ((title ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              title!.toUpperCase(),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
        for (final it in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2.5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text('$it', style: const TextStyle(fontSize: 13.5, height: 1.4))),
              ],
            ),
          ),
      ],
    );
  }

  Widget _chips(BuildContext context, Map s) {
    final items = (s['items'] is List) ? (s['items'] as List) : const [];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final it in items)
          Chip(
            label: Text('$it', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
      ],
    );
  }

  Widget _callout(BuildContext context, Map s) {
    final tone = _str(s, 'tone') ?? 'info';
    final color = switch (tone) {
      'success' => StudioColors.success,
      'warning' => StudioColors.warning,
      'error' => StudioColors.danger,
      _ => StudioColors.info,
    };
    final icon = switch (tone) {
      'success' => Icons.check_circle_rounded,
      'warning' => Icons.warning_amber_rounded,
      'error' => Icons.error_rounded,
      _ => Icons.info_rounded,
    };
    final scheme = context.colors;
    final title = _str(s, 'title');
    final text = _str(s, 'text');
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ((title ?? '').isNotEmpty)
                  Text(title!, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                if ((text ?? '').isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: (title ?? '').isNotEmpty ? 2 : 0),
                    child: Text(
                      text!,
                      style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.85)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(BuildContext context, Map s) {
    final scheme = context.colors;
    final items = _maps(s['items']);
    return Column(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 110,
                  child: Text(
                    _str(items[i], 'key') ?? '',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.58)),
                  ),
                ),
                Expanded(
                  child: Text(
                    _str(items[i], 'value') ?? '—',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
          if (i < items.length - 1) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ],
      ],
    );
  }

  Widget _table(BuildContext context, Map s) {
    final scheme = context.colors;
    final headers = (s['headers'] is List)
        ? (s['headers'] as List).map((e) => '$e').toList()
        : <String>[];
    final rawRows = _maps(s['rows']);

    // Each row may be a plain list of cells, or a map carrying one.
    List<String> cellsOf(Map row) {
      for (final v in row.values) {
        if (v is List) return v.map((e) => '$e').toList();
      }
      return [for (final v in row.values) '$v'];
    }

    final rows = rawRows.map(cellsOf).toList();
    if (headers.isEmpty && rows.isEmpty) return const SizedBox.shrink();
    var cols = headers.isNotEmpty ? headers.length : 0;
    for (final r in rows) {
      if (r.length > cols) cols = r.length;
    }
    if (cols == 0) return const SizedBox.shrink();
    const cellW = 120.0;

    Widget cell(String text, {bool header = false}) => SizedBox(
          width: cellW,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: header ? 12 : 12.5,
                fontWeight: header ? FontWeight.w700 : FontWeight.w400,
                height: 1.35,
              ),
            ),
          ),
        );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (headers.isNotEmpty)
            Container(
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  for (var c = 0; c < cols; c++)
                    cell(c < headers.length ? headers[c] : '', header: true),
                ],
              ),
            ),
          for (final r in rows)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < cols; c++) cell(c < r.length ? r[c] : ''),
              ],
            ),
        ],
      ),
    );
  }
}
