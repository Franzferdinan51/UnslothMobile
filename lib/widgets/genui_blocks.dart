import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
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
    'candlestick' || 'candlestickchart' || 'ohlc' || 'pricechart' => _chart(context, s),
    'table' => _table(context, s),
    'list' || 'bullets' => _list(context, s),
    'checklist' || 'check' || 'todo' => _checklist(context, s),
    'steps' || 'plan' => _steps(context, s),
    'timeline' || 'history' => _timeline(context, s),
    'cards' || 'grid' || 'tiles' => _cards(context, s),
    'keyvalue' || 'kv' || 'facts' => _kv(context, s),
    'callout' || 'alert' || 'note' || 'banner' => _callout(context, s),
    'chips' || 'tags' || 'pills' => _chips(context, s),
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

Widget _chart(BuildContext context, Map s) {
  final scheme = context.colors;
  final rawType = (gstr(s, 'type') ?? '').toLowerCase();
  var kind = (gstr(s, 'kind') ?? gstr(s, 'chart') ?? gstr(s, 'chartType') ?? '').toLowerCase();
  if (kind.isEmpty) {
    kind = rawType.contains('area')
        ? 'area'
        : rawType.contains('bar') || rawType.contains('column')
            ? 'bar'
            : 'line';
  }
  if (kind.contains('area') || kind.contains('filled')) kind = 'area';
  if (kind.contains('bar') || kind.contains('column')) kind = 'bar';
  var labels = glabels(s['labels']);
  final names = <String>[];
  final series = <List<double>>[];
  final raw = s['data'] ?? s['values'] ?? s['points'] ?? s['closes'];

  void addSeries(List<double> vals, String name) {
    if (vals.isEmpty) return;
    series.add(vals);
    names.add(name);
  }

  final rawSeries = s['series'] ?? s['datasets'];
  dynamic labelSource = raw;
  if (rawSeries is Map) {
    // {"series": {"Spot": [..], "Futures": [..]}}
    for (final e in rawSeries.entries) {
      addSeries(gvalues(e.value), '${e.key}');
    }
  } else if (rawSeries is List && rawSeries.isNotEmpty) {
    for (final ser in gmaps(rawSeries)) {
      final pts = ser['values'] ?? ser['data'] ?? ser['points'] ?? ser['close'];
      if (labelSource == null && pts is List && pts.isNotEmpty && pts.first is Map) labelSource = pts;
      addSeries(
        gvalues(pts),
        (gstr(ser, 'name') ?? gstr(ser, 'label') ?? '').toString(),
      );
    }
  } else if (raw is Map) {
    // {"data": {"2026-01-01": 88764, ...}}
    final keys = raw.keys.map((k) => '$k').toList();
    if (labels.isEmpty) labels = keys;
    addSeries(gvalues(raw.values.toList()), gstr(s, 'name') ?? '');
  } else {
    addSeries(gvalues(raw), gstr(s, 'name') ?? '');
  }
  // [{date: "...", price: 88764}, ...] or [[x, y], ...]: take x labels from
  // the points when the section has no explicit "labels".
  if (labels.isEmpty &&
      labelSource is List &&
      labelSource.isNotEmpty &&
      (labelSource.first is Map || labelSource.first is List)) {
    labels = glabels(labelSource);
  }
  if (series.isEmpty) return const SizedBox.shrink();
  var count = 0;
  for (final sr in series) {
    if (sr.length > count) count = sr.length;
  }
  if (count == 0) return const SizedBox.shrink();
  final unit = gstr(s, 'unit') ?? '';

  final palette = <Color>[
    scheme.primary,
    StudioColors.info,
    StudioColors.warning,
    StudioColors.success,
    StudioColors.danger,
  ];
  final colors = [for (var i = 0; i < series.length; i++) palette[i % palette.length]];

  String fmt(num v) {
    if (v == v.roundToDouble() && v.abs() < 1e9) return '${v.toInt()}';
    if (v.abs() >= 1000) return v.toStringAsFixed(0);
    return v.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }

  var minV = double.infinity;
  var maxV = -double.infinity;
  for (final sr in series) {
    for (final v in sr) {
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
  }
  if (minV == maxV) {
    minV = minV - 1;
    maxV = maxV + 1;
  }
  final isBar = kind == 'bar';

  String shortLabel(String t) {
    final s = t.trim();
    if (s.length <= 8) return s;
    // 2026-01-15 → strip the year; other long labels get ellipsised.
    final iso = RegExp(r'^\d{4}-(\d{2})-(\d{2})').firstMatch(s);
    if (iso != null) return '${iso.group(1)}-${iso.group(2)}';
    return '${s.substring(0, 7)}…';
  }

  final xLabels = <int, String>{};
  if (labels.isNotEmpty) {
    final n = labels.length;
    xLabels[0] = shortLabel(labels.first);
    if (n > 2) xLabels[(n / 2).floor()] = shortLabel(labels[(n / 2).floor()]);
    if (n > 1) xLabels[n - 1] = shortLabel(labels.last);
  }

  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(
            'high $unit${fmt(maxV)} · low $unit${fmt(minV)}',
            style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
          ),
          const Spacer(),
          if (series.length > 1)
            Flexible(
              child: Wrap(
                spacing: 8,
                children: [
                  for (var i = 0; i < series.length; i++)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(width: 8, height: 8, decoration: BoxDecoration(color: colors[i], shape: BoxShape.circle)),
                        const SizedBox(width: 4),
                        Text(
                          names[i].isEmpty ? 'Series ${i + 1}' : names[i],
                          style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.65)),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
      const SizedBox(height: 6),
      SizedBox(
        height: 150,
        width: double.infinity,
        child: CustomPaint(
          painter: _ChartPainter(
            series: series,
            colors: colors,
            isBar: isBar,
            fill: kind == 'area',
            gridColor: scheme.onSurface.withValues(alpha: 0.08),
            minV: minV,
            maxV: maxV,
          ),
        ),
      ),
      if (xLabels.isNotEmpty) ...[
        const SizedBox(height: 4),
        Row(
          children: [
            for (var i = 0; i < count; i++)
              if (xLabels.containsKey(i) && xLabels[i]!.isNotEmpty)
                Expanded(
                  child: Text(
                    xLabels[i]!,
                    textAlign: i == 0 ? TextAlign.start : (i == count - 1 ? TextAlign.end : TextAlign.center),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
                  ),
                ),
          ],
        ),
      ],
    ],
  );
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.series,
    required this.colors,
    required this.isBar,
    required this.fill,
    required this.gridColor,
    required this.minV,
    required this.maxV,
  });

  final List<List<double>> series;
  final List<Color> colors;
  final bool isBar;
  final bool fill;
  final Color gridColor;
  final double minV;
  final double maxV;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var g = 1; g <= 3; g++) {
      final y = size.height * g / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final span = maxV - minV;
    if (span <= 0) return;
    double yOf(double v) => size.height - ((v - minV) / span) * (size.height - 8) - 4;

    if (isBar) {
      var n = 0;
      for (final sr in series) {
        if (sr.length > n) n = sr.length;
      }
      if (n == 0) return;
      final groupW = size.width / n;
      final barW = (groupW * 0.62) / series.length;
      for (var i = 0; i < n; i++) {
        for (var s = 0; s < series.length; s++) {
          if (i >= series[s].length) continue;
          final v = series[s][i];
          final x = i * groupW + groupW * 0.19 + s * barW;
          final top = yOf(v);
          final baseline = yOf(minV < 0 && maxV > 0 ? 0 : minV);
          final rect = Rect.fromLTRB(
            x,
            top.clamp(0.0, size.height),
            x + barW * 0.86,
            baseline.clamp(0.0, size.height),
          );
          canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)), Paint()..color = colors[s].withValues(alpha: 0.85));
        }
      }
      return;
    }

    for (var s = 0; s < series.length; s++) {
      final sr = series[s];
      if (sr.isEmpty) continue;
      final dx = sr.length == 1 ? 0.0 : size.width / (sr.length - 1);
      final path = Path();
      final fillPath = Path();
      for (var i = 0; i < sr.length; i++) {
        final x = sr.length == 1 ? size.width / 2 : i * dx;
        final y = yOf(sr[i]);
        if (i == 0) {
          path.moveTo(x, y);
          fillPath.moveTo(x, size.height);
          fillPath.lineTo(x, y);
        } else {
          path.lineTo(x, y);
          fillPath.lineTo(x, y);
        }
      }
      if (fill && sr.length > 1) {
        fillPath.lineTo(sr.length == 1 ? size.width / 2 : size.width, size.height);
        fillPath.close();
        canvas.drawPath(
          fillPath,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [colors[s].withValues(alpha: 0.28), colors[s].withValues(alpha: 0.02)],
            ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = colors[s]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      // Dots when the series is short enough to read.
      if (sr.length <= 40) {
        for (var i = 0; i < sr.length; i++) {
          final x = sr.length == 1 ? size.width / 2 : i * dx;
          canvas.drawCircle(Offset(x, yOf(sr[i])), 2.3, Paint()..color = colors[s]);
        }
      } else if (sr.length > 0) {
        canvas.drawCircle(
          Offset(size.width, yOf(sr.last)),
          3.2,
          Paint()..color = colors[s],
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.series != series || old.minV != minV || old.maxV != maxV || old.isBar != isBar || old.fill != fill;
}

// ---------------------------------------------------------------------------
// Table
// ---------------------------------------------------------------------------

Widget _table(BuildContext context, Map s) {
  final scheme = context.colors;
  final headers = s['headers'] is List ? (s['headers'] as List).map((e) => '$e').toList() : <String>[];

  List<String> cellsOf(dynamic row) {
    if (row is List) return row.map((e) => e == null ? '' : '$e').toList();
    if (row is Map) {
      // A row may be a plain map of column -> value, or carry a cells list.
      for (final k in const ['cells', 'values', 'row', 'data']) {
        if (row[k] is List) return (row[k] as List).map((e) => '$e').toList();
      }
      if (headers.isNotEmpty) {
        return [for (final h in headers) row[h] == null ? '' : '${row[h]}'];
      }
      return [for (final v in row.values) '$v'];
    }
    return ['$row'];
  }

  final rawRows = s['rows'] is List ? (s['rows'] as List) : (s['items'] is List ? (s['items'] as List) : const []);
  final rows = rawRows.map(cellsOf).where((r) => r.isNotEmpty).toList();
  if (headers.isEmpty && rows.isEmpty) return const SizedBox.shrink();
  var cols = headers.isNotEmpty ? headers.length : 0;
  for (final r in rows) {
    if (r.length > cols) cols = r.length;
  }
  if (cols == 0) return const SizedBox.shrink();
  const cellW = 122.0;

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
                for (var c = 0; c < cols; c++) cell(c < headers.length ? headers[c] : '', header: true),
              ],
            ),
          ),
        for (var ri = 0; ri < rows.length; ri++)
          Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: ri < rows.length - 1
                    ? BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5))
                    : BorderSide.none,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < cols; c++) cell(c < rows[ri].length ? rows[ri][c] : ''),
              ],
            ),
          ),
      ],
    ),
  );
}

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

Widget _checklist(BuildContext context, Map s) {
  final scheme = context.colors;
  final items = s['items'] is List ? (s['items'] as List) : const [];
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final raw in items)
        Builder(builder: (context) {
          final map = raw is Map ? raw : <String, dynamic>{'text': raw};
          final text = gstr(map, 'text') ?? gstr(map, 'title') ?? gstr(map, 'label') ?? '$raw';
          final checked = map['checked'] == true || map['done'] == true;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  checked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: checked ? StudioColors.success : scheme.onSurface.withValues(alpha: 0.4),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      fontWeight: checked ? FontWeight.w500 : FontWeight.w400,
                      color: checked ? scheme.onSurface.withValues(alpha: 0.6) : scheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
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

Widget _cards(BuildContext context, Map s) {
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
          Container(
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
              ],
            ),
          ),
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

Widget _chips(BuildContext context, Map s) {
  final items = s['items'] is List ? (s['items'] as List) : const [];
  return Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final it in items)
        Chip(
          label: Text(
            it is Map ? (gstr(it, 'label') ?? gstr(it, 'text') ?? '$it') : '$it',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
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
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          url,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            height: 90,
            alignment: Alignment.center,
            color: scheme.onSurface.withValues(alpha: 0.05),
            child: const Icon(Icons.broken_image_outlined, size: 22),
          ),
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : Container(height: 90, alignment: Alignment.center, child: const CircularProgressIndicator(strokeWidth: 2)),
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

Widget _code(BuildContext context, Map s) {
  final scheme = context.colors;
  final lang = gstr(s, 'language') ?? gstr(s, 'lang') ?? '';
  final code = gstr(s, 'code') ?? gstr(s, 'text') ?? '';
  if (code.isEmpty) return const SizedBox.shrink();
  return Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: scheme.onSurface.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)))),
          child: Row(
            children: [
              Text(lang.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: scheme.onSurface.withValues(alpha: 0.55))),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                tooltip: 'Copy',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Code copied')));
                },
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(10),
          child: SelectableText(
            code,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
          ),
        ),
      ],
    ),
  );
}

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
