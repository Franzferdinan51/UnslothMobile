import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import 'genui_interactive.dart';
import 'genui_parse.dart';

const _labelStyle = TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.6);
const _hint = TextStyle(fontSize: 12.5, height: 1.35);

/// Renders one GenUI section object. Returns null for unknown types so the
/// card skips them instead of breaking.
Widget? buildGenUiSection(
  BuildContext context,
  Map s, {
  ValueChanged<String>? onPrompt,
  int depth = 0,
}) {
  final rawType = (gstr(s, 'type') ?? gstr(s, 'kind') ?? '').trim().toLowerCase();
  final Widget? body = switch (rawType) {
    'stats' || 'kpis' || 'metrics' || 'stat' => _stats(context, s),
    'progress' || 'gauge' || 'meters' || 'bars' => _progress(context, s),
    'chart' || 'graph' || 'sparkline' || 'linechart' || 'line_chart' || 'barchart' || 'bar_chart' ||
    'areachart' || 'area_chart' || 'stockchart' || 'stock' || 'financial' || 'financialchart' ||
    'candlestick' || 'candlestickchart' || 'ohlc' || 'pricechart' || 'pie' || 'piechart' || 'pie_chart' ||
    'donut' || 'doughnut' || 'donutchart' || 'donut_chart' => GenUiChartBlock(spec: s),
    'table' => GenUiTableBlock(spec: s),
    'list' || 'bullets' => _list(context, s),
    'checklist' || 'check' || 'todo' => GenUiChecklistBlock(spec: s),
    'quiz' || 'flashcards' || 'flashcard' || 'study' => GenUiQuizBlock(spec: s),
    'poll' || 'choice' || 'vote' || 'voting' || 'choicepicker' || 'choice_picker' => GenUiPollBlock(spec: s, onPrompt: onPrompt),
    'slider' || 'calculator' || 'calc' || 'whatif' || 'what_if' || 'simulate' || 'simulator' => GenUiSliderBlock(spec: s),
    'form' || 'questionnaire' || 'survey' => GenUiFormBlock(spec: s, onPrompt: onPrompt),
    'accordion' || 'faq' || 'fold' || 'collapsible' => GenUiAccordionBlock(
        spec: s,
        onPrompt: onPrompt,
        depth: depth,
        builder: (ctx, map, p, d) => buildGenUiSection(ctx, map, onPrompt: p, depth: d) ?? const SizedBox.shrink(),
      ),
    'diff' || 'patch' || 'unifieddiff' || 'changes' => GenUiDiffBlock(spec: s),
    'imagegrid' || 'image_grid' || 'gallery' || 'photos' || 'photogrid' => GenUiImageGridBlock(spec: s),
    'carousel' || 'slides' || 'deck' || 'swiper' => GenUiCarouselBlock(spec: s, onPrompt: onPrompt),
    'heatmap' || 'calendar' || 'activity' || 'contributions' => GenUiHeatmapBlock(spec: s),
    'steps' || 'plan' => _steps(context, s),
    'timeline' || 'history' => _timeline(context, s),
    'cards' || 'grid' || 'tiles' => _cards(context, s, onPrompt),
    'keyvalue' || 'kv' || 'facts' => _kv(context, s),
    'callout' || 'alert' || 'note' || 'banner' => _callout(context, s),
    'chips' || 'tags' || 'pills' || 'followups' || 'follow_ups' => _chips(context, s, onPrompt),
    'links' || 'sources' || 'references' => _links(context, s),
    'quote' || 'blockquote' => _quote(context, s),
    'image' || 'img' || 'picture' => _image(context, s),
    'code' || 'snippet' => _code(context, s),
    'tabs' || 'tabbed' => _tabs(context, s, onPrompt, depth),
    _ => null,
  };
  if (body == null) return null;
  return _withTitle(context, s, body);
}

Widget _withTitle(BuildContext context, Map s, Widget child) {
  final scheme = context.colors;
  final title = gstr(s, 'title');
  final subtitle = gstr(s, 'subtitle');
  if ((title ?? '').isEmpty && (subtitle ?? '').isEmpty) return child;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if ((title ?? '').isNotEmpty)
        Padding(
          padding: EdgeInsets.only(bottom: (subtitle ?? '').isEmpty ? 6 : 2),
          child: Text(
            title!.toUpperCase(),
            style: _labelStyle.copyWith(color: scheme.onSurface.withValues(alpha: 0.55)),
          ),
        ),
      if ((subtitle ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(subtitle!, style: _hint.copyWith(color: scheme.onSurface.withValues(alpha: 0.6))),
        ),
      child,
    ],
  );
}

Color _toneColor(String? tone) => switch ((tone ?? '').toLowerCase()) {
      'success' || 'ok' || 'done' => StudioColors.success,
      'warning' || 'warn' => StudioColors.warning,
      'error' || 'danger' || 'failed' => StudioColors.danger,
      _ => StudioColors.info,
    };

IconData _toneIcon(String? tone) => switch ((tone ?? '').toLowerCase()) {
      'success' || 'ok' || 'done' => Icons.check_circle_rounded,
      'warning' || 'warn' => Icons.warning_amber_rounded,
      'error' || 'danger' || 'failed' => Icons.error_rounded,
      _ => Icons.info_rounded,
    };

// ---------------------------------------------------------------------------
// Stats / KPI tiles
// ---------------------------------------------------------------------------

Widget _stats(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = gmaps(s['items']);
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
                (gstr(it, 'label') ?? '').toUpperCase(),
                style: _labelStyle.copyWith(fontSize: 10, letterSpacing: 0.5, color: scheme.onSurface.withValues(alpha: 0.55)),
              ),
              const SizedBox(height: 2),
              Text(
                gstr(it, 'value') ?? '—',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.3),
              ),
              if ((gstr(it, 'delta') ?? '').isNotEmpty)
                Text(
                  gstr(it, 'delta')!,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: gstr(it, 'delta')!.trim().startsWith('-') ? StudioColors.danger : StudioColors.success,
                  ),
                ),
            ],
          ),
        ),
    ],
  );
}

// ---------------------------------------------------------------------------
// Progress bars
// ---------------------------------------------------------------------------

Widget _progress(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = gmaps(s['items']);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final it in items) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                gstr(it, 'label') ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${gstr(it, 'value') ?? ''}${gstr(it, 'unit') ?? ''}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: () {
              final v = gnum(it, 'value') ?? 0;
              final max = gnum(it, 'max') ?? 100;
              if (max <= 0) return 0.0;
              return (v / max).clamp(0.0, 1.0);
            }(),
            minHeight: 8,
            backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
            valueColor: AlwaysStoppedAnimation<Color>(it['tone'] != null ? _toneColor(gstr(it, 'tone')) : scheme.primary),
          ),
        ),
        const SizedBox(height: 10),
      ],
    ],
  );
}

// ---------------------------------------------------------------------------
// Charts (bar / line / area)
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Table
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// List / checklist / steps / timeline
// ---------------------------------------------------------------------------

Widget _list(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = s['items'] is List ? (s['items'] as List) : const [];
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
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
              Expanded(
                child: Text(
                  it is Map ? (gstr(it, 'text') ?? gstr(it, 'title') ?? '$it') : '$it',
                  style: const TextStyle(fontSize: 13.5, height: 1.4),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

Widget _steps(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = gmaps(s['items']);
  if (items.isEmpty) return const SizedBox.shrink();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var i = 0; i < items.length; i++)
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 26,
                child: Column(
                  children: [
                    _stepDot(context, items[i], i),
                    if (i < items.length - 1)
                      Expanded(
                        child: Container(
                          width: 2,
                          margin: const EdgeInsets.symmetric(vertical: 2),
                          color: scheme.outlineVariant.withValues(alpha: 0.7),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: i < items.length - 1 ? 10 : 0, top: 1),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        gstr(items[i], 'title') ?? gstr(items[i], 'label') ?? gstr(items[i], 'text') ?? 'Step ${i + 1}',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.3),
                      ),
                      if ((gstr(items[i], 'detail') ?? gstr(items[i], 'text') ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            gstr(items[i], 'detail') ?? gstr(items[i], 'text')!,
                            style: _hint.copyWith(color: scheme.onSurface.withValues(alpha: 0.7)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

Widget _stepDot(BuildContext context, Map step, int index) {
  final scheme = context.colors;
  final status = (gstr(step, 'status') ?? (step['done'] == true ? 'done' : 'pending')).toLowerCase();
  final Color color;
  final IconData? icon;
  switch (status) {
    case 'done' || 'complete' || 'completed' || 'success':
      color = StudioColors.success;
      icon = Icons.check_rounded;
    case 'running' || 'active' || 'in_progress' || 'doing':
      color = scheme.primary;
      icon = Icons.autorenew_rounded;
    case 'failed' || 'error' || 'blocked':
      color = StudioColors.danger;
      icon = Icons.close_rounded;
    default:
      color = scheme.onSurface.withValues(alpha: 0.35);
      icon = null;
  }
  return Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      shape: BoxShape.circle,
      border: Border.all(color: color.withValues(alpha: 0.55)),
    ),
    alignment: Alignment.center,
    child: icon != null
        ? Icon(icon, size: 13, color: color)
        : Text('${index + 1}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
  );
}

Widget _timeline(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = gmaps(s['items']);
  if (items.isEmpty) return const SizedBox.shrink();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var i = 0; i < items.length; i++)
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 48,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    gstr(items[i], 'time') ?? gstr(items[i], 'date') ?? '',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.55)),
                  ),
                ),
              ),
              SizedBox(
                width: 18,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: items[i]['tone'] != null ? _toneColor(gstr(items[i], 'tone')) : scheme.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    if (i < items.length - 1)
                      Expanded(child: Container(width: 1.5, margin: const EdgeInsets.only(top: 2), color: scheme.outlineVariant.withValues(alpha: 0.8))),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: i < items.length - 1 ? 12 : 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if ((gstr(items[i], 'title') ?? '').isNotEmpty)
                        Text(gstr(items[i], 'title')!, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.3)),
                      if ((gstr(items[i], 'text') ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(gstr(items[i], 'text')!, style: _hint.copyWith(color: scheme.onSurface.withValues(alpha: 0.72))),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

// ---------------------------------------------------------------------------
// Cards
// ---------------------------------------------------------------------------

Widget _cards(BuildContext context, Map s, ValueChanged<String>? onPrompt) {
  final scheme = context.colors;
  final items = gmaps(s['items']);
  if (items.isEmpty) return const SizedBox.shrink();
  return LayoutBuilder(builder: (context, c) {
    final two = c.maxWidth >= 340;
    final w = two ? (c.maxWidth - 10) / 2 : c.maxWidth;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final it in items)
          Builder(builder: (context) {
            final cardPrompt = (gstr(it, 'prompt') ?? gstr(it, 'send') ?? '').toString();
            final cardUrl = (gstr(it, 'url') ?? gstr(it, 'link') ?? '').toString();
            final tappable = (cardPrompt.isNotEmpty && onPrompt != null) || cardUrl.isNotEmpty;
            final box = Container(
            width: w,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.045),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ((gstr(it, 'badge') ?? '').isNotEmpty || it['tone'] != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: _toneColor(gstr(it, 'tone')).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        gstr(it, 'badge') ?? gstr(it, 'tone') ?? '',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: _toneColor(gstr(it, 'tone'))),
                      ),
                    ),
                  ),
                Text(
                  gstr(it, 'title') ?? '',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.3),
                ),
                if ((gstr(it, 'text') ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      gstr(it, 'text')!,
                      style: _hint.copyWith(color: scheme.onSurface.withValues(alpha: 0.72)),
                    ),
                  ),
                if (tappable)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(cardUrl.isNotEmpty ? Icons.open_in_new_rounded : Icons.arrow_forward_rounded, size: 12, color: scheme.primary),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            (gstr(it, 'cta') ?? (cardUrl.isNotEmpty ? 'Open' : 'Ask')).toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.primary),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            );
            if (!tappable) return box;
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                if (cardUrl.isNotEmpty) {
                  _openUrl(context, cardUrl);
                } else if (onPrompt != null) {
                  onPrompt(cardPrompt);
                }
              },
              child: box,
            );
          }),
      ],
    );
  });
}

// ---------------------------------------------------------------------------
// Key/value, callout, chips, links, quote, image, code
// ---------------------------------------------------------------------------

Widget _kv(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = gmaps(s['items']);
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
                  gstr(items[i], 'key') ?? gstr(items[i], 'label') ?? '',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.58)),
                ),
              ),
              Expanded(
                child: Text(
                  gstr(items[i], 'value') ?? '—',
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

Widget _callout(BuildContext context, Map s) {
  final tone = gstr(s, 'tone');
  final color = _toneColor(tone);
  final icon = _toneIcon(tone);
  final scheme = context.colors;
  final title = gstr(s, 'title');
  final text = gstr(s, 'text') ?? gstr(s, 'body');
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
                  child: Text(text!, style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.85))),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _chips(BuildContext context, Map s, ValueChanged<String>? onPrompt) {
  final scheme = context.colors;
  final items = s['items'] is List ? (s['items'] as List) : const [];
  final followup = s['followup'] == true || s['followups'] == true || s['interactive'] == true;
  return Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final it in items)
        Builder(builder: (context) {
          final map = it is Map ? it : null;
          final label = map != null ? (gstr(map, 'label') ?? gstr(map, 'text') ?? '$it') : '$it';
          final prompt = map != null ? (gstr(map, 'prompt') ?? gstr(map, 'send')) : null;
          final url = map != null ? (gstr(map, 'url') ?? gstr(map, 'link')) : null;
          final act = (prompt != null && prompt.isNotEmpty && onPrompt != null) ||
              (url != null && url.isNotEmpty) ||
              (followup && onPrompt != null);
          if (!act) {
            return Chip(
              label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            );
          }
          return ActionChip(
            avatar: Icon(url != null && url.isNotEmpty ? Icons.open_in_new_rounded : Icons.arrow_forward_rounded, size: 13, color: scheme.primary),
            label: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.primary)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: () {
              if (url != null && url.isNotEmpty) {
                _openUrl(context, url);
              } else if (prompt != null && prompt.isNotEmpty) {
                onPrompt!(prompt);
              } else {
                onPrompt!(label);
              }
            },
          );
        }),
    ],
  );
}

Widget _links(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = gmaps(s['items']);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final it in items)
        Builder(builder: (context) {
          final url = gstr(it, 'url') ?? gstr(it, 'href') ?? gstr(it, 'link') ?? '';
          final title = gstr(it, 'title') ?? gstr(it, 'label') ?? url;
          final site = gstr(it, 'site') ?? gstr(it, 'source') ?? _hostOf(url);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: url.isEmpty ? null : () => _openUrl(context, url),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.link_rounded, size: 16, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          if (site.isNotEmpty)
                            Text(site, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55))),
                        ],
                      ),
                    ),
                    Icon(Icons.open_in_new_rounded, size: 14, color: scheme.onSurface.withValues(alpha: 0.5)),
                  ],
                ),
              ),
            ),
          );
        }),
    ],
  );
}

String _hostOf(String url) {
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return '';
  return u.host.replaceFirst('www.', '');
}

Future<void> _openUrl(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return;
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Link copied')));
    }
  }
}

Widget _quote(BuildContext context, Map s) {
  final scheme = context.colors;
  final text = gstr(s, 'text') ?? gstr(s, 'quote') ?? '';
  final by = gstr(s, 'by') ?? gstr(s, 'author') ?? gstr(s, 'source') ?? '';
  if (text.isEmpty) return const SizedBox.shrink();
  return Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
    decoration: BoxDecoration(
      color: scheme.onSurface.withValues(alpha: 0.035),
      borderRadius: BorderRadius.circular(10),
      border: Border(left: BorderSide(color: scheme.primary.withValues(alpha: 0.55), width: 3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: const TextStyle(fontSize: 13.5, fontStyle: FontStyle.italic, height: 1.45)),
        if (by.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('— $by', style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.6))),
          ),
      ],
    ),
  );
}

Widget _image(BuildContext context, Map s) {
  final scheme = context.colors;
  final url = gstr(s, 'url') ?? gstr(s, 'src') ?? gstr(s, 'image') ?? '';
  final caption = gstr(s, 'caption') ?? gstr(s, 'alt') ?? '';
  if (url.isEmpty) return const SizedBox.shrink();
  final cacheW = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round().clamp(200, 1400);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showGenUiImage(context, url, caption: caption),
        child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          url,
          width: double.infinity,
          fit: BoxFit.cover,
          cacheWidth: cacheW,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => Container(
            height: 90,
            alignment: Alignment.center,
            color: scheme.onSurface.withValues(alpha: 0.05),
            child: const Icon(Icons.broken_image_outlined, size: 22),
          ),
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : Container(height: 90, alignment: Alignment.center, child: const CircularProgressIndicator(strokeWidth: 2)),
        ),
      ),
      ),
      if (caption.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(caption, style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.6))),
        ),
    ],
  );
}

Widget _code(BuildContext context, Map s) => GenUiCodeBlock(spec: s);

// ---------------------------------------------------------------------------
// Tabs (nested sections)
// ---------------------------------------------------------------------------

Widget _tabs(BuildContext context, Map s, ValueChanged<String>? onPrompt, int depth) {
  final tabs = gmaps(s['tabs']);
  final items = tabs.isNotEmpty ? tabs : gmaps(s['items']);
  if (items.isEmpty) return const SizedBox.shrink();
  if (depth >= 2) {
    // Too deep to nest: flatten the first tab.
    return _tabContent(context, items.first, onPrompt, depth);
  }
  return _GenUiTabs(tabs: items, onPrompt: onPrompt, depth: depth);
}

Widget _tabContent(BuildContext context, Map tab, ValueChanged<String>? onPrompt, int depth) {
  final sections = gmaps(tab['sections']);
  if (sections.isNotEmpty) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final sec in sections)
          Builder(builder: (context) {
            final w = buildGenUiSection(context, sec, onPrompt: onPrompt, depth: depth + 1);
            return w == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 10), child: w);
          }),
      ],
    );
  }
  return buildGenUiSection(context, {...tab, 'type': tab['type'] ?? 'list'}, onPrompt: onPrompt, depth: depth + 1) ??
      const SizedBox.shrink();
}

class _GenUiTabs extends StatefulWidget {
  const _GenUiTabs({required this.tabs, required this.onPrompt, required this.depth});

  final List<Map> tabs;
  final ValueChanged<String>? onPrompt;
  final int depth;

  @override
  State<_GenUiTabs> createState() => _GenUiTabsState();
}

class _GenUiTabsState extends State<_GenUiTabs> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final i = _index.clamp(0, widget.tabs.length - 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var t = 0; t < widget.tabs.length; t++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      gstr(widget.tabs[t], 'label') ?? gstr(widget.tabs[t], 'title') ?? 'Tab ${t + 1}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    selected: t == i,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _index = t),
                  ),
                ),
            ],
          ),
        ),
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
          decoration: BoxDecoration(
            color: scheme.onSurface.withValues(alpha: 0.025),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: _tabContent(context, widget.tabs[i], widget.onPrompt, widget.depth),
        ),
      ],
    );
  }
}
