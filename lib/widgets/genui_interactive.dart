import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import 'common.dart';
import 'genui_parse.dart';

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// Stable 64-bit FNV-1a hash — used to key persisted block state (checklists)
/// so a tick survives closing and reopening the chat.
String guiHash(String s) {
  var h = 0xcbf29ce484222325;
  for (final c in utf8.encode(s)) {
    h ^= c;
    h = (h * 0x100000001b3) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

List<Color> _palette(ColorScheme scheme) => [
      scheme.primary,
      StudioColors.info,
      StudioColors.warning,
      StudioColors.success,
      StudioColors.danger,
      scheme.tertiary,
    ];

String _fmtNum(num v) {
  if (v == v.roundToDouble() && v.abs() < 1e12) return v.toInt().toString();
  if (v.abs() >= 1000) return v.toStringAsFixed(0);
  return v.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
}

Future<void> showGenUiImage(BuildContext context, String url, {String caption = ''}) async {
  if (url.isEmpty) return;
  final scheme = context.colors;
  await showStudioSheet(
    context: context,
    isScrollControlled: true,
    scroll: true,
    builder: (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: InteractiveViewer(
            maxScale: 4,
            child: Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Container(
                height: 140,
                alignment: Alignment.center,
                color: scheme.onSurface.withValues(alpha: 0.05),
                child: const Icon(Icons.broken_image_outlined),
              ),
            ),
          ),
        ),
        if (caption.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(caption, style: TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.75))),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy image link'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: url));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Image link copied')));
                },
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Interactive checklist (ticks persist on the device)
// ---------------------------------------------------------------------------

class GenUiChecklistBlock extends StatefulWidget {
  const GenUiChecklistBlock({super.key, required this.spec});
  final Map spec;

  @override
  State<GenUiChecklistBlock> createState() => _GenUiChecklistBlockState();
}

class _GenUiChecklistBlockState extends State<GenUiChecklistBlock> {
  late final List<Map> _items = _parse(widget.spec);
  final Set<int> _on = {};
  String _key = '';
  bool _ready = false;

  static List<Map> _parse(Map spec) {
    final raw = spec['items'];
    if (raw is! List) return const [];
    return [
      for (final e in raw) e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{'text': e},
    ];
  }

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _items.length; i++) {
      if (_items[i]['checked'] == true || _items[i]['done'] == true) _on.add(i);
    }
    _key = 'genui.cl.${guiHash(jsonEncode(widget.spec))}';
    _restore();
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_key);
      if (saved != null && mounted) {
        setState(() {
          _on
            ..clear()
            ..addAll(saved.map(int.tryParse).whereType<int>().where((i) => i >= 0 && i < _items.length));
        });
      }
    } catch (_) {}
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _toggle(int i) async {
    setState(() {
      if (!_on.remove(i)) _on.add(i);
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, _on.map((e) => '$e').toList());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    if (_items.isEmpty) return const SizedBox.shrink();
    final checked = _on.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.spec['counter'] != false || _items.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Text(
                  '$checked / ${_items.length} done',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.primary),
                ),
                if (checked > 0) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: checked / _items.length,
                        minHeight: 4,
                        backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        for (var i = 0; i < _items.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _toggle(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _on.contains(i) ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 19,
                    color: _on.contains(i) ? StudioColors.success : scheme.onSurface.withValues(alpha: 0.42),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      gstr(_items[i], 'text') ?? gstr(_items[i], 'title') ?? gstr(_items[i], 'label') ?? '${_items[i]}',
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        fontWeight: _on.contains(i) ? FontWeight.w500 : FontWeight.w400,
                        color: _on.contains(i) ? scheme.onSurface.withValues(alpha: 0.55) : scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (!_ready) const SizedBox.shrink(),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Sortable table
// ---------------------------------------------------------------------------

class GenUiTableBlock extends StatefulWidget {
  const GenUiTableBlock({super.key, required this.spec});
  final Map spec;

  @override
  State<GenUiTableBlock> createState() => _GenUiTableBlockState();
}

class _GenUiTableBlockState extends State<GenUiTableBlock> {
  int? _sortCol;
  bool _asc = true;

  @override
  void didUpdateWidget(covariant GenUiTableBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.spec, widget.spec)) {
      _sortCol = null;
      _asc = true;
    }
  }

  List<String> _headers() => widget.spec['headers'] is List
      ? (widget.spec['headers'] as List).map((e) => '$e').toList()
      : <String>[];

  List<String> _cells(dynamic row, List<String> headers) {
    if (row is List) return row.map((e) => e == null ? '' : '$e').toList();
    if (row is Map) {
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

  double? _num(String s) => double.tryParse(s.replaceAll(RegExp(r'[$€£¥%,\s]'), ''));

  void _sortBy(int col) {
    setState(() {
      if (_sortCol == col) {
        _asc = !_asc;
        if (!_asc) return;
      } else {
        _sortCol = col;
        _asc = false; // first tap: biggest / Z→A first, second flips
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final headers = _headers();
    final rawRows = widget.spec['rows'] is List
        ? (widget.spec['rows'] as List)
        : (widget.spec['items'] is List ? (widget.spec['items'] as List) : const []);
    var rows = rawRows.map((r) => _cells(r, headers)).where((r) => r.isNotEmpty).toList();
    if (headers.isEmpty && rows.isEmpty) return const SizedBox.shrink();
    var cols = headers.isNotEmpty ? headers.length : 0;
    for (final r in rows) {
      if (r.length > cols) cols = r.length;
    }
    if (cols == 0) return const SizedBox.shrink();

    if (_sortCol != null && _sortCol! < cols) {
      final col = _sortCol!;
      rows = [...rows]..sort((a, b) {
          final av = col < a.length ? a[col] : '';
          final bv = col < b.length ? b[col] : '';
          final an = _num(av), bn = _num(bv);
          int cmp;
          if (an != null && bn != null) {
            cmp = an.compareTo(bn);
          } else {
            cmp = av.toLowerCase().compareTo(bv.toLowerCase());
          }
          return _asc ? cmp : -cmp;
        });
    }

    const cellW = 122.0;
    final interactive = widget.spec['sortable'] != false;

    Widget cell(String text, {bool header = false, int? col}) {
      final sorted = header && _sortCol == col;
      return SizedBox(
        width: cellW,
        child: InkWell(
          onTap: (header && interactive && col != null) ? () => _sortBy(col) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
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
                if (header && interactive)
                  Icon(
                    sorted ? (_asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : Icons.unfold_more_rounded,
                    size: 12,
                    color: sorted ? scheme.primary : scheme.onSurface.withValues(alpha: 0.35),
                  ),
              ],
            ),
          ),
        ),
      );
    }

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
                  for (var c = 0; c < cols; c++) cell(c < headers.length ? headers[c] : '', header: true, col: c),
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
}

// ---------------------------------------------------------------------------
// Interactive chart: line/area/bar with scrubbing + pie/donut
// ---------------------------------------------------------------------------

class GenUiChartBlock extends StatefulWidget {
  const GenUiChartBlock({super.key, required this.spec});
  final Map spec;

  @override
  State<GenUiChartBlock> createState() => _GenUiChartBlockState();
}

class _GenUiChartBlockState extends State<GenUiChartBlock> {
  int? _sel;

  @override
  void didUpdateWidget(covariant GenUiChartBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.spec, widget.spec)) _sel = null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final s = widget.spec;
    final rawType = (gstr(s, 'type') ?? '').toLowerCase();
    var kind = (gstr(s, 'kind') ?? gstr(s, 'chart') ?? gstr(s, 'chartType') ?? '').toLowerCase();
    if (kind.isEmpty) {
      kind = rawType.contains('area')
          ? 'area'
          : rawType.contains('bar') || rawType.contains('column')
              ? 'bar'
              : rawType.contains('pie') || rawType.contains('donut')
                  ? 'pie'
                  : 'line';
    }
    if (kind.contains('pie') || kind.contains('donut')) return _pie(context, s);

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
      for (final e in rawSeries.entries) {
        addSeries(gvalues(e.value), '${e.key}');
      }
    } else if (rawSeries is List && rawSeries.isNotEmpty) {
      for (final ser in gmaps(rawSeries)) {
        final pts = ser['values'] ?? ser['data'] ?? ser['points'] ?? ser['close'];
        if (labelSource == null && pts is List && pts.isNotEmpty && pts.first is Map) labelSource = pts;
        addSeries(gvalues(pts), (gstr(ser, 'name') ?? gstr(ser, 'label') ?? '').toString());
      }
    } else if (raw is Map) {
      final keys = raw.keys.map((k) => '$k').toList();
      if (labels.isEmpty) labels = keys;
      addSeries(gvalues(raw.values.toList()), gstr(s, 'name') ?? '');
    } else {
      addSeries(gvalues(raw), gstr(s, 'name') ?? '');
    }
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
    final colors = _palette(scheme);
    final isBar = kind == 'bar';

    var minV = double.infinity;
    var maxV = -double.infinity;
    for (final sr in series) {
      for (final v in sr) {
        if (v < minV) minV = v;
        if (v > maxV) maxV = v;
      }
    }
    if (minV == maxV) {
      minV -= 1;
      maxV += 1;
    }

    String shortLabel(String t) {
      final x = t.trim();
      if (x.length <= 8) return x;
      final iso = RegExp(r'^\d{4}-(\d{2})-(\d{2})').firstMatch(x);
      if (iso != null) return '${iso.group(1)}-${iso.group(2)}';
      return '${x.substring(0, 7)}…';
    }

    final xLabels = <int, String>{};
    if (labels.isNotEmpty) {
      final n = labels.length;
      xLabels[0] = shortLabel(labels.first);
      if (n > 2) xLabels[(n / 2).floor()] = shortLabel(labels[(n / 2).floor()]);
      if (n > 1) xLabels[n - 1] = shortLabel(labels.last);
    }

    final sel = _sel?.clamp(0, count - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: sel == null
                  ? Text(
                      'high ${unit.isEmpty ? '' : '$unit '}${_fmtNum(maxV)} · low ${unit.isEmpty ? '' : '$unit '}${_fmtNum(minV)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
                    )
                  : Row(
                      children: [
                        Text(
                          labels.isNotEmpty && sel < labels.length ? labels[sel] : 'Point ${sel + 1}',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 6),
                        for (var i = 0; i < series.length && i < 3; i++)
                          if (sel < series[i].length)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Text(
                                '${series.length > 1 && names[i].isNotEmpty ? '${names[i]} ' : ''}${unit.isEmpty ? '' : '$unit '}${_fmtNum(series[i][sel])}',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: colors[i % colors.length]),
                              ),
                            ),
                      ],
                    ),
            ),
            if (sel != null)
              GestureDetector(
                onTap: () => setState(() => _sel = null),
                child: Icon(Icons.close_rounded, size: 14, color: scheme.onSurface.withValues(alpha: 0.5)),
              )
            else if (series.length > 1)
              Flexible(
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < series.length; i++)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 8, height: 8, decoration: BoxDecoration(color: colors[i % colors.length], shape: BoxShape.circle)),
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
          child: LayoutBuilder(
            builder: (ctx, c) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _pick(d.localPosition.dx, c.maxWidth, count, isBar),
              onHorizontalDragStart: (d) => _pick(d.localPosition.dx, c.maxWidth, count, isBar),
              onHorizontalDragUpdate: (d) => _pick(d.localPosition.dx, c.maxWidth, count, isBar),
              child: RepaintBoundary(
                child: CustomPaint(
                painter: GenUiChartPainter(
                  series: series,
                  colors: colors,
                  isBar: isBar,
                  fill: kind == 'area',
                  gridColor: scheme.onSurface.withValues(alpha: 0.08),
                  minV: minV,
                  maxV: maxV,
                  selected: sel,
                  selectColor: scheme.onSurface.withValues(alpha: 0.35),
                ),
                ),
              ),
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
        if (s['hint'] == null && count >= 3 && sel == null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Tap or drag across the chart to read a value',
              style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.42)),
            ),
          ),
      ],
    );
  }

  void _pick(double dx, double width, int count, bool isBar) {
    if (width <= 0 || count <= 0) return;
    final t = (dx / width).clamp(0.0, 1.0);
    final i = isBar ? (t * count).floor().clamp(0, count - 1) : (t * (count - 1)).round().clamp(0, count - 1);
    if (i != _sel) setState(() => _sel = i);
  }

  Widget _pie(BuildContext context, Map s) {
    final scheme = context.colors;
    final raw = s['values'] ?? s['slices'] ?? s['data'] ?? s['items'];
    final given = glabels(s['labels']);
    final labels = <String>[];
    final vals = <double>[];
    if (raw is List) {
      for (var i = 0; i < raw.length; i++) {
        final e = raw[i];
        if (e is Map) {
          labels.add((gstr(e, 'label') ?? gstr(e, 'name') ?? (i < given.length ? given[i] : '')).toString());
          vals.add(_asNumLoose(e['value'] ?? e['amount'] ?? e['count'] ?? e['y']) ?? 0);
        } else {
          labels.add(i < given.length ? given[i] : '');
          vals.add(_asNumLoose(e) ?? 0);
        }
      }
    } else if (raw is Map) {
      for (final e in raw.entries) {
        labels.add('${e.key}');
        vals.add(_asNumLoose(e.value) ?? 0);
      }
    }
    final total = vals.fold<double>(0, (a, b) => a + (b > 0 ? b : 0));
    if (vals.isEmpty || total <= 0) return const SizedBox.shrink();
    final colors = _palette(scheme);
    final unit = gstr(s, 'unit') ?? '';
    final donut = (gstr(s, 'kind') ?? '').toLowerCase().contains('donut') || s['donut'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 150,
          width: double.infinity,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _PiePainter(values: vals, colors: colors, donut: donut, hole: donut ? 0.58 : 0),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            for (var i = 0; i < vals.length; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 9, height: 9, decoration: BoxDecoration(color: colors[i % colors.length], shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                  Text(
                    '${labels[i].isEmpty ? 'Item ${i + 1}' : labels[i]} · ${unit.isEmpty ? '' : '$unit '}${_fmtNum(vals[i])} (${(vals[i] / total * 100).toStringAsFixed(0)}%)',
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.75)),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

double? _asNumLoose(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) {
    final t = v.trim().replaceAll(',', '').replaceAll(RegExp(r'[$€£¥%\s]'), '');
    return double.tryParse(t);
  }
  return null;
}

class GenUiChartPainter extends CustomPainter {
  GenUiChartPainter({
    required this.series,
    required this.colors,
    required this.isBar,
    required this.fill,
    required this.gridColor,
    required this.minV,
    required this.maxV,
    this.selected,
    this.selectColor,
  });

  final List<List<double>> series;
  final List<Color> colors;
  final bool isBar;
  final bool fill;
  final Color gridColor;
  final double minV;
  final double maxV;
  final int? selected;
  final Color? selectColor;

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

    var n = 0;
    for (final sr in series) {
      if (sr.length > n) n = sr.length;
    }
    if (n == 0) return;

    // Selection marker behind everything.
    final sel = selected;
    if (sel != null && sel >= 0 && sel < n && !isBar) {
      final x = n == 1 ? size.width / 2 : (size.width / (n - 1)) * sel;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()
        ..color = (selectColor ?? gridColor).withValues(alpha: 0.7)
        ..strokeWidth = 1.2);
    }

    if (isBar) {
      final groupW = size.width / n;
      final barW = (groupW * 0.62) / series.length;
      for (var i = 0; i < n; i++) {
        if (sel == i) {
          final rect = Rect.fromLTWH(i * groupW, 0, groupW, size.height);
          canvas.drawRect(rect, Paint()..color = gridColor.withValues(alpha: 1));
        }
        for (var s = 0; s < series.length; s++) {
          if (i >= series[s].length) continue;
          final v = series[s][i];
          final x = i * groupW + groupW * 0.19 + s * barW;
          final top = yOf(v);
          final baseline = yOf(minV < 0 && maxV > 0 ? 0 : minV);
          final rect = Rect.fromLTRB(x, top.clamp(0.0, size.height), x + barW * 0.86, baseline.clamp(0.0, size.height));
          canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)), Paint()..color = colors[s % colors.length].withValues(alpha: 0.85));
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
      final col = colors[s % colors.length];
      if (fill && sr.length > 1) {
        fillPath.lineTo(size.width, size.height);
        fillPath.close();
        canvas.drawPath(
          fillPath,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [col.withValues(alpha: 0.28), col.withValues(alpha: 0.02)],
            ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = col
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      if (sr.length <= 40) {
        for (var i = 0; i < sr.length; i++) {
          final x = sr.length == 1 ? size.width / 2 : i * dx;
          final big = sel == i;
          canvas.drawCircle(Offset(x, yOf(sr[i])), big ? 4.5 : 2.3, Paint()..color = col);
          if (big) canvas.drawCircle(Offset(x, yOf(sr[i])), 2, Paint()..color = Colors.white);
        }
      } else {
        canvas.drawCircle(Offset(size.width, yOf(sr.last)), 3.2, Paint()..color = col);
      }
    }
  }

  @override
  bool shouldRepaint(GenUiChartPainter old) =>
      old.series != series || old.minV != minV || old.maxV != maxV || old.isBar != isBar || old.fill != fill || old.selected != selected;
}

class _PiePainter extends CustomPainter {
  _PiePainter({required this.values, required this.colors, required this.donut, required this.hole});
  final List<double> values;
  final List<Color> colors;
  final bool donut;
  final double hole;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<double>(0, (a, b) => a + (b > 0 ? b : 0));
    if (total <= 0) return;
    final radius = math.min(size.width, size.height) / 2 - 4;
    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: center, radius: radius);
    var start = -math.pi / 2;
    if (donut) {
      final inner = radius * hole;
      final stroke = radius - inner;
      final mid = Rect.fromCircle(center: center, radius: inner + stroke / 2);
      for (var i = 0; i < values.length; i++) {
        final sweep = (values[i].clamp(0, total) / total) * math.pi * 2;
        if (sweep <= 0) continue;
        canvas.drawArc(
          mid,
          start + 0.02,
          math.max(0.0, sweep - 0.04),
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..color = colors[i % colors.length].withValues(alpha: 0.9),
        );
        start += sweep;
      }
      return;
    }
    for (var i = 0; i < values.length; i++) {
      final sweep = (values[i].clamp(0, total) / total) * math.pi * 2;
      if (sweep <= 0) continue;
      canvas.drawArc(
        rect,
        start + 0.015,
        math.max(0.0, sweep - 0.03),
        true,
        Paint()..color = colors[i % colors.length].withValues(alpha: 0.9),
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_PiePainter old) => old.values != values || old.donut != donut;
}

// ---------------------------------------------------------------------------
// Quiz / flashcards
// ---------------------------------------------------------------------------

class GenUiQuizBlock extends StatefulWidget {
  const GenUiQuizBlock({super.key, required this.spec});
  final Map spec;

  @override
  State<GenUiQuizBlock> createState() => _GenUiQuizBlockState();
}

class _GenUiQuizBlockState extends State<GenUiQuizBlock> {
  final Map<int, int> _picked = {}; // question index -> option index
  int _card = 0;
  bool _flipped = false;

  List<Map> get _cards {
    final raw = widget.spec['cards'] ?? widget.spec['flashcards'];
    return raw is List ? gmaps(raw) : const [];
  }

  List<Map> get _questions {
    final raw = widget.spec['questions'] ?? widget.spec['items'];
    return raw is List ? gmaps(raw) : const [];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    if (_cards.isNotEmpty) return _buildCards(context, scheme);
    final qs = _questions;
    if (qs.isEmpty) return const SizedBox.shrink();
    var correct = 0;
    for (var i = 0; i < qs.length; i++) {
      final a = _ansIndex(qs[i]);
      if (a != null && _picked[i] == a) correct++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            '${_picked.length} of ${qs.length} answered · $correct correct',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.primary),
          ),
        ),
        for (var i = 0; i < qs.length; i++) _question(context, scheme, qs[i], i),
      ],
    );
  }

  int? _ansIndex(Map q) {
    final a = q['answer'] ?? q['correct'] ?? q['answerIndex'];
    if (a is num) return a.toInt();
    if (a is String) {
      final opts = q['options'] ?? q['choices'];
      if (opts is List) {
        final ai = opts.indexWhere((o) => '$o'.trim().toLowerCase() == a.trim().toLowerCase());
        if (ai >= 0) return ai;
      }
      final n = int.tryParse(a.trim());
      if (n != null) return n;
    }
    return null;
  }

  Widget _question(BuildContext context, ColorScheme scheme, Map q, int qi) {
    final optsRaw = q['options'] ?? q['choices'];
    final opts = optsRaw is List ? optsRaw : const [];
    final ans = _ansIndex(q);
    final picked = _picked[qi];
    final explain = (gstr(q, 'explain') ?? gstr(q, 'explanation') ?? '').toString();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${qi + 1}. ${gstr(q, 'q') ?? gstr(q, 'question') ?? gstr(q, 'text') ?? 'Question'}',
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.35),
          ),
          const SizedBox(height: 6),
          for (var oi = 0; oi < opts.length; oi++)
            Builder(builder: (context) {
              final isAns = ans != null && oi == ans;
              final isPicked = picked == oi;
              final revealed = picked != null;
              final Color border;
              final Color? bg;
              if (!revealed) {
                border = scheme.outlineVariant;
                bg = null;
              } else if (isAns) {
                border = StudioColors.success;
                bg = StudioColors.success.withValues(alpha: 0.12);
              } else if (isPicked) {
                border = StudioColors.danger;
                bg = StudioColors.danger.withValues(alpha: 0.10);
              } else {
                border = scheme.outlineVariant.withValues(alpha: 0.6);
                bg = null;
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: revealed ? null : () => setState(() => _picked[qi] = oi),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: bg ?? scheme.onSurface.withValues(alpha: 0.035),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            opts[oi] is Map
                                ? (gstr(Map<String, dynamic>.from(opts[oi]), 'label') ?? gstr(Map<String, dynamic>.from(opts[oi]), 'text') ?? '${opts[oi]}')
                                : '${opts[oi]}',
                            style: const TextStyle(fontSize: 13, height: 1.3),
                          ),
                        ),
                        if (revealed && isAns) const Icon(Icons.check_circle_rounded, size: 16, color: StudioColors.success),
                        if (revealed && isPicked && !isAns) const Icon(Icons.cancel_rounded, size: 16, color: StudioColors.danger),
                      ],
                    ),
                  ),
                ),
              );
            }),
          if (picked != null && explain.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                explain,
                style: TextStyle(fontSize: 12, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.7)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCards(BuildContext context, ColorScheme scheme) {
    final cards = _cards;
    final i = _card.clamp(0, cards.length - 1);
    final c = cards[i];
    final front = (gstr(c, 'front') ?? gstr(c, 'q') ?? gstr(c, 'term') ?? gstr(c, 'title') ?? '').toString();
    final back = (gstr(c, 'back') ?? gstr(c, 'a') ?? gstr(c, 'definition') ?? gstr(c, 'text') ?? '').toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Card ${i + 1} of ${cards.length}',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.primary),
        ),
        const SizedBox(height: 6),
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => _flipped = !_flipped),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Container(
              key: ValueKey('$i-$_flipped'),
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 96),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _flipped ? scheme.primary.withValues(alpha: 0.10) : scheme.onSurface.withValues(alpha: 0.045),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _flipped ? scheme.primary.withValues(alpha: 0.45) : scheme.outlineVariant),
              ),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _flipped ? back : front,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: _flipped ? 14 : 15,
                      fontWeight: _flipped ? FontWeight.w500 : FontWeight.w700,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _flipped ? 'Tap to flip back' : 'Tap to reveal',
                    style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45)),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: i == 0 ? null : () => setState(() {
                _card = i - 1;
                _flipped = false;
              }),
              icon: const Icon(Icons.chevron_left_rounded, size: 18),
              label: const Text('Prev'),
            ),
            const Spacer(),
            FilledButton.tonalIcon(
              onPressed: i >= cards.length - 1 ? null : () => setState(() {
                _card = i + 1;
                _flipped = false;
              }),
              icon: const Icon(Icons.chevron_right_rounded, size: 18),
              label: const Text('Next'),
              iconAlignment: IconAlignment.end,
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Poll / choice
// ---------------------------------------------------------------------------

class GenUiPollBlock extends StatefulWidget {
  const GenUiPollBlock({super.key, required this.spec, this.onPrompt});
  final Map spec;
  final ValueChanged<String>? onPrompt;

  @override
  State<GenUiPollBlock> createState() => _GenUiPollBlockState();
}

class _GenUiPollBlockState extends State<GenUiPollBlock> {
  final Set<int> _picked = {};
  bool _sent = false;

  List<Map> _options() {
    final raw = widget.spec['options'] ?? widget.spec['choices'] ?? widget.spec['items'];
    if (raw is! List) return const [];
    return [for (final e in raw) e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{'label': '$e'}];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final opts = _options();
    if (opts.isEmpty) return const SizedBox.shrink();
    final multi = widget.spec['multi'] == true || widget.spec['multiSelect'] == true;
    final question = (gstr(widget.spec, 'question') ?? gstr(widget.spec, 'prompt') ?? '').toString();
    final votes = [for (final o in opts) (_asNumLoose(o['votes'] ?? o['count'] ?? o['value']) ?? 0)];
    final hasVotes = votes.any((v) => v > 0);
    final nowVotes = [
      for (var i = 0; i < opts.length; i++) votes[i] + (_sent && _picked.contains(i) ? 1 : 0),
    ];
    final total = nowVotes.fold<double>(0, (a, b) => a + b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (question.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(question, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.35)),
          ),
        for (var i = 0; i < opts.length; i++)
          Builder(builder: (context) {
            final label = (gstr(opts[i], 'label') ?? gstr(opts[i], 'text') ?? 'Option ${i + 1}').toString();
            final picked = _picked.contains(i);
            final pct = total > 0 ? nowVotes[i] / total : 0.0;
            final showBar = _sent && (hasVotes || true);
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _sent
                    ? null
                    : () => setState(() {
                          if (multi) {
                            if (!_picked.remove(i)) _picked.add(i);
                          } else {
                            _picked
                              ..clear()
                              ..add(i);
                          }
                        }),
                child: Stack(
                  children: [
                    if (showBar)
                      Positioned.fill(
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: pct.clamp(0.0, 1.0),
                          child: Container(
                            decoration: BoxDecoration(
                              color: (picked ? scheme.primary : scheme.onSurface.withValues(alpha: 0.35)).withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: picked ? scheme.primary.withValues(alpha: 0.7) : scheme.outlineVariant,
                          width: picked ? 1.4 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            multi
                                ? (picked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded)
                                : (picked ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded),
                            size: 17,
                            color: picked ? scheme.primary : scheme.onSurface.withValues(alpha: 0.45),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(label, style: const TextStyle(fontSize: 13, height: 1.3))),
                          if (showBar)
                            Text(
                              '${(pct * 100).round()}%',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.onSurface.withValues(alpha: 0.65)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        const SizedBox(height: 2),
        Row(
          children: [
            FilledButton.tonal(
              onPressed: (_sent || _picked.isEmpty) ? null : () => _submit(opts),
              child: Text(multi ? 'Send choices' : 'Send choice'),
            ),
            const SizedBox(width: 8),
            if (_sent)
              TextButton(
                onPressed: () => setState(() {
                  _sent = false;
                  _picked.clear();
                }),
                child: const Text('Clear'),
              ),
          ],
        ),
      ],
    );
  }

  void _submit(List<Map> opts) {
    setState(() => _sent = true);
    final chosen = [
      for (final i in _picked)
        if (i < opts.length) gstr(opts[i], 'label') ?? gstr(opts[i], 'text') ?? 'Option ${i + 1}',
    ];
    final prompt = (gstr(widget.spec, 'send') ?? gstr(widget.spec, 'followup') ?? '').toString();
    if (widget.onPrompt != null) {
      widget.onPrompt!(prompt.isNotEmpty ? '$prompt ${chosen.join(', ')}' : 'I chose: ${chosen.join(', ')}');
    }
  }
}

// ---------------------------------------------------------------------------
// Slider / calculator / what-if
// ---------------------------------------------------------------------------

class GenUiSliderBlock extends StatefulWidget {
  const GenUiSliderBlock({super.key, required this.spec});
  final Map spec;

  @override
  State<GenUiSliderBlock> createState() => _GenUiSliderBlockState();
}

class _GenUiSliderBlockState extends State<GenUiSliderBlock> {
  final Map<String, double> _values = {};

  List<Map> get _inputs {
    final raw = widget.spec['inputs'] ?? widget.spec['sliders'] ?? widget.spec['items'];
    return raw is List ? gmaps(raw) : const [];
  }

  List<Map> get _outputs {
    final raw = widget.spec['outputs'] ?? widget.spec['result'] ?? widget.spec['results'];
    if (raw is Map) return [Map<String, dynamic>.from(raw)];
    return raw is List ? gmaps(raw) : const [];
  }

  String _keyOf(Map it, int i) => (gstr(it, 'id') ?? gstr(it, 'key') ?? gstr(it, 'name') ?? 'x$i').toString();

  @override
  void initState() {
    super.initState();
    _initValues();
  }

  @override
  void didUpdateWidget(covariant GenUiSliderBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.spec, widget.spec)) _initValues();
  }

  void _initValues() {
    final ins = _inputs;
    for (var i = 0; i < ins.length; i++) {
      final k = _keyOf(ins[i], i);
      final v = _asNumLoose(ins[i]['value'] ?? ins[i]['default'] ?? ins[i]['start']);
      _values[k] = v ?? (_minOf(ins[i]) + _maxOf(ins[i])) / 2;
    }
  }

  double _minOf(Map it) => _asNumLoose(it['min']) ?? 0;
  double _maxOf(Map it) => _asNumLoose(it['max']) ?? 100;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final ins = _inputs;
    if (ins.isEmpty && _outputs.isEmpty) return const SizedBox.shrink();
    final unit = (gstr(widget.spec, 'unit') ?? '').toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_outputs.isNotEmpty)
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final o in _outputs)
                Builder(builder: (context) {
                  final label = (gstr(o, 'label') ?? gstr(o, 'title') ?? 'Result').toString();
                  final expr = gstr(o, 'expr') ?? gstr(o, 'formula');
                  double? val;
                  if (expr != null && expr.isNotEmpty) {
                    val = evalGenUiExpr(expr, _values);
                  } else {
                    val = _asNumLoose(o['value'] ?? o['base'] ?? o['amount']);
                    if (val != null) {
                      final coeffs = o['coeffs'] ?? o['per'];
                      if (coeffs is Map) {
                        for (final e in coeffs.entries) {
                          val = val! + (_values['${e.key}'] ?? 0) * (_asNumLoose(e.value) ?? 0);
                        }
                      }
                    }
                  }
                  final unitOf = (gstr(o, 'unit') ?? unit).toString();
                  final prefix = (gstr(o, 'prefix') ?? '').toString();
                  return Container(
                    constraints: const BoxConstraints(minWidth: 112),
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
                          label.toUpperCase(),
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          val == null ? '—' : '$prefix${_fmtNum(val)}${unitOf.isEmpty ? '' : ' $unitOf'}',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.3),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        const SizedBox(height: 6),
        for (var i = 0; i < ins.length; i++)
          Builder(builder: (context) {
            final it = ins[i];
            final k = _keyOf(it, i);
            final min = _minOf(it);
            final max = _maxOf(it);
            final step = _asNumLoose(it['step']) ?? 0;
            final cur = (_values[k] ?? min).clamp(min, max < min ? min : max).toDouble();
            final unitOf = (gstr(it, 'unit') ?? unit).toString();
            final divisions = step > 0 && max > min ? ((max - min) / step).round().clamp(1, 200) : null;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        (gstr(it, 'label') ?? gstr(it, 'name') ?? k).toString(),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      '${_fmtNum(cur)}${unitOf.isEmpty ? '' : ' $unitOf'}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.primary),
                    ),
                  ],
                ),
                Slider(
                  value: cur,
                  min: min,
                  max: max < min ? min + 1 : max,
                  divisions: divisions,
                  onChanged: (v) => setState(() => _values[k] = v),
                ),
              ],
            );
          }),
        if (widget.spec['note'] != null)
          Text(
            '${widget.spec['note']}',
            style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
          ),
      ],
    );
  }
}

/// Tiny safe arithmetic evaluator for what-if calculators: numbers, variable
/// names, + - * / ^ ( ), and pow/sqrt/abs/min/max/round/floor/ceil.
double? evalGenUiExpr(String expr, Map<String, double> vars) {
  try {
    final tokens = <String>[];
    var i = 0;
    while (i < expr.length) {
      final c = expr[i];
      if (c.trim().isEmpty) {
        i++;
        continue;
      }
      if ('+-*/^(),'.contains(c)) {
        tokens.add(c);
        i++;
        continue;
      }
      if (RegExp(r'[0-9.]').hasMatch(c)) {
        var j = i;
        while (j < expr.length && RegExp(r'[0-9.]').hasMatch(expr[j])) {
          j++;
        }
        tokens.add(expr.substring(i, j));
        i = j;
        continue;
      }
      if (RegExp(r'[A-Za-z_]').hasMatch(c)) {
        var j = i;
        while (j < expr.length && RegExp(r'[A-Za-z0-9_]').hasMatch(expr[j])) {
          j++;
        }
        tokens.add(expr.substring(i, j));
        i = j;
        continue;
      }
      return null;
    }
    final p = _ExprParser(tokens, vars);
    final v = p.parseExpr();
    if (p.pos != tokens.length || v.isNaN || v.isInfinite) return null;
    return v;
  } catch (_) {
    return null;
  }
}

class _ExprParser {
  _ExprParser(this.t, this.vars);
  final List<String> t;
  final Map<String, double> vars;
  int pos = 0;

  String? _peek() => pos < t.length ? t[pos] : null;
  bool _eat(String tok) {
    if (_peek() == tok) {
      pos++;
      return true;
    }
    return false;
  }

  double parseExpr() => parseAdd();
  double parseAdd() {
    var v = parseMul();
    while (true) {
      if (_eat('+')) {
        v += parseMul();
      } else if (_eat('-')) {
        v -= parseMul();
      } else {
        return v;
      }
    }
  }

  double parseMul() {
    var v = parsePow();
    while (true) {
      if (_eat('*')) {
        v *= parsePow();
      } else if (_eat('/')) {
        final d = parsePow();
        v = d == 0 ? double.nan : v / d;
      } else {
        return v;
      }
    }
  }

  double parsePow() {
    final base = parseUnary();
    if (_eat('^')) return math.pow(base, parsePow()).toDouble();
    return base;
  }

  double parseUnary() {
    if (_eat('-')) return -parseUnary();
    if (_eat('+')) return parseUnary();
    return parseAtom();
  }

  double parseAtom() {
    final tok = _peek();
    if (tok == null) throw const FormatException('end');
    if (_eat('(')) {
      final v = parseExpr();
      if (!_eat(')')) throw const FormatException(')');
      return v;
    }
    pos++;
    final n = double.tryParse(tok);
    if (n != null) return n;
    if (_eat('(')) {
      final args = <double>[];
      if (!_eat(')')) {
        args.add(parseExpr());
        while (_eat(',')) {
          args.add(parseExpr());
        }
        if (!_eat(')')) throw const FormatException(')');
      }
      switch (tok.toLowerCase()) {
        case 'pow':
          return args.length >= 2 ? math.pow(args[0], args[1]).toDouble() : double.nan;
        case 'sqrt':
          return args.isNotEmpty ? math.sqrt(args[0]) : double.nan;
        case 'abs':
          return args.isNotEmpty ? args[0].abs() : double.nan;
        case 'min':
          return args.reduce(math.min);
        case 'max':
          return args.reduce(math.max);
        case 'round':
          return args.isNotEmpty ? args[0].roundToDouble() : double.nan;
        case 'floor':
          return args.isNotEmpty ? args[0].floorToDouble() : double.nan;
        case 'ceil':
          return args.isNotEmpty ? args[0].ceilToDouble() : double.nan;
        default:
          throw FormatException(tok);
      }
    }
    final v = vars[tok] ?? vars[tok.toLowerCase()];
    if (v == null) throw FormatException(tok);
    return v;
  }
}

// ---------------------------------------------------------------------------
// Form (collects answers and sends them as a prompt)
// ---------------------------------------------------------------------------

class GenUiFormBlock extends StatefulWidget {
  const GenUiFormBlock({super.key, required this.spec, this.onPrompt});
  final Map spec;
  final ValueChanged<String>? onPrompt;

  @override
  State<GenUiFormBlock> createState() => _GenUiFormBlockState();
}

class _GenUiFormBlockState extends State<GenUiFormBlock> {
  final Map<String, TextEditingController> _text = {};
  final Map<String, String> _choice = {};
  final Map<String, bool> _toggle = {};
  final Map<String, double> _slider = {};
  bool _sent = false;
  String? _error;

  List<Map> get _fields {
    final raw = widget.spec['fields'] ?? widget.spec['inputs'] ?? widget.spec['items'];
    return raw is List ? gmaps(raw) : const [];
  }

  String _nameOf(Map f, int i) => (gstr(f, 'name') ?? gstr(f, 'id') ?? gstr(f, 'key') ?? 'field${i + 1}').toString();

  @override
  void initState() {
    super.initState();
    final fs = _fields;
    for (var i = 0; i < fs.length; i++) {
      final f = fs[i];
      final n = _nameOf(f, i);
      final type = (gstr(f, 'type') ?? 'text').toLowerCase();
      if (type == 'select' || type == 'choice' || type == 'radio' || type == 'segmented') {
        final opts = f['options'] ?? f['choices'];
        final cur = gstr(f, 'value');
        if (opts is List && opts.isNotEmpty) {
          final list = [for (final o in opts) o is Map ? (gstr(Map<String, dynamic>.from(o), 'label') ?? gstr(Map<String, dynamic>.from(o), 'value') ?? '$o') : '$o'];
          _choice[n] = (cur != null && list.contains(cur)) ? cur : list.first;
        }
      } else if (type == 'toggle' || type == 'switch' || type == 'checkbox') {
        _toggle[n] = f['value'] == true;
      } else if (type == 'slider' || type == 'range' || type == 'number_slider') {
        final min = _asNumLoose(f['min']) ?? 0;
        final max = _asNumLoose(f['max']) ?? 100;
        _slider[n] = _asNumLoose(f['value']) ?? (min + max) / 2;
      } else {
        _text[n] = TextEditingController(text: (gstr(f, 'value') ?? '').toString());
      }
    }
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> _values() {
    final fs = _fields;
    final out = <String, String>{};
    for (var i = 0; i < fs.length; i++) {
      final f = fs[i];
      final n = _nameOf(f, i);
      final type = (gstr(f, 'type') ?? 'text').toLowerCase();
      if (_text.containsKey(n)) {
        out[n] = _text[n]!.text.trim();
      } else if (_choice.containsKey(n)) {
        out[n] = _choice[n]!;
      } else if (_toggle.containsKey(n)) {
        out[n] = _toggle[n]! ? 'yes' : 'no';
      } else if (_slider.containsKey(n)) {
        out[n] = _fmtNum(_slider[n]!) + ((gstr(f, 'unit') ?? '').toString().isEmpty ? '' : ' ${gstr(f, 'unit')}');
      } else if (type == 'date' || type == 'datetime') {
        out[n] = '';
      }
    }
    return out;
  }

  void _submit() {
    final fs = _fields;
    final vals = _values();
    for (var i = 0; i < fs.length; i++) {
      final f = fs[i];
      final n = _nameOf(f, i);
      if (f['required'] == true && (vals[n] ?? '').isEmpty) {
        setState(() => _error = '${gstr(f, 'label') ?? n} is required');
        return;
      }
    }
    setState(() {
      _error = null;
      _sent = true;
    });
    final template = gstr(widget.spec, 'prompt') ?? gstr(widget.spec, 'send') ?? '';
    final labels = {
      for (var i = 0; i < fs.length; i++) _nameOf(fs[i], i): (gstr(fs[i], 'label') ?? _nameOf(fs[i], i)).toString(),
    };
    String msg;
    if (template.trim().isNotEmpty) {
      msg = template;
      vals.forEach((k, v) {
        msg = msg.replaceAll('{{$k}}', v).replaceAll('{$k}', v);
      });
      // Any placeholder left over gets a key: value line appended.
      final leftover = RegExp(r'\{\{?\w+\}?\}');
      if (leftover.hasMatch(msg)) {
        final pairs = vals.entries.map((e) => '${labels[e.key] ?? e.key}: ${e.value}').join('; ');
        msg = '${msg.replaceAll(leftover, '').trim()}\n$pairs'.trim();
      }
    } else {
      final pairs = vals.entries.map((e) => '${labels[e.key] ?? e.key}: ${e.value}').join('; ');
      final title = gstr(widget.spec, 'title') ?? 'Form';
      msg = '$title — $pairs';
    }
    widget.onPrompt?.call(msg);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final fs = _fields;
    if (fs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < fs.length; i++) _field(context, scheme, fs[i], i),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(_error!, style: const TextStyle(fontSize: 12, color: StudioColors.danger, fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 2),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _sent ? null : _submit,
              icon: Icon(_sent ? Icons.check_rounded : Icons.send_rounded, size: 16),
              label: Text(_sent ? 'Sent' : (gstr(widget.spec, 'submit') ?? 'Send answers')),
            ),
            if (_sent) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => setState(() => _sent = false),
                child: const Text('Edit again'),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _field(BuildContext context, ColorScheme scheme, Map f, int i) {
    final n = _nameOf(f, i);
    final type = (gstr(f, 'type') ?? 'text').toLowerCase();
    final label = (gstr(f, 'label') ?? gstr(f, 'title') ?? n).toString();
    final hint = (gstr(f, 'placeholder') ?? gstr(f, 'hint') ?? '').toString();
    final enabled = !_sent;
    Widget child;
    switch (type) {
      case 'select' || 'choice' || 'radio' || 'segmented':
        final opts = f['options'] ?? f['choices'];
        final list = opts is List
            ? [
                for (final o in opts)
                  o is Map ? (gstr(Map<String, dynamic>.from(o), 'label') ?? gstr(Map<String, dynamic>.from(o), 'value') ?? '$o') : '$o',
              ]
            : const <String>[];
        child = Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final o in list)
              ChoiceChip(
                label: Text(o),
                selected: _choice[n] == o,
                onSelected: enabled ? (_) => setState(() => _choice[n] = o) : null,
              ),
          ],
        );
      case 'toggle' || 'switch' || 'checkbox':
        child = Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
            Switch(
              value: _toggle[n] ?? false,
              onChanged: enabled ? (v) => setState(() => _toggle[n] = v) : null,
            ),
          ],
        );
      case 'slider' || 'range' || 'number_slider':
        final min = _asNumLoose(f['min']) ?? 0;
        final max = _asNumLoose(f['max']) ?? 100;
        final unit = (gstr(f, 'unit') ?? '').toString();
        child = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                Text('${_fmtNum(_slider[n] ?? min)}${unit.isEmpty ? '' : ' $unit'}',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.primary)),
              ],
            ),
            Slider(
              value: (_slider[n] ?? min).clamp(min, max < min ? min : max).toDouble(),
              min: min,
              max: max < min ? min + 1 : max,
              onChanged: enabled ? (v) => setState(() => _slider[n] = v) : null,
            ),
          ],
        );
      case 'textarea' || 'multiline' || 'text_area':
        child = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            TextField(
              controller: _text[n],
              enabled: enabled,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(hintText: hint, border: const OutlineInputBorder()),
            ),
          ],
        );
      case 'toggle_' || 'none':
        child = const SizedBox.shrink();
      default:
        child = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            TextField(
              controller: _text[n],
              enabled: enabled,
              keyboardType: (type == 'number' || type == 'int' || type == 'email' || type == 'phone') ? TextInputType.number : TextInputType.text,
              decoration: InputDecoration(hintText: hint, border: const OutlineInputBorder()),
            ),
          ],
        );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: type == 'toggle' || type == 'switch' || type == 'checkbox' ? 2 : 10),
      child: child,
    );
  }
}

// ---------------------------------------------------------------------------
// Accordion / FAQ (collapsible nested sections)
// ---------------------------------------------------------------------------

class GenUiAccordionBlock extends StatefulWidget {
  const GenUiAccordionBlock({super.key, required this.spec, this.onPrompt, required this.depth, required this.builder});
  final Map spec;
  final ValueChanged<String>? onPrompt;
  final int depth;
  final Widget Function(BuildContext, Map, ValueChanged<String>?, int) builder;

  @override
  State<GenUiAccordionBlock> createState() => _GenUiAccordionBlockState();
}

class _GenUiAccordionBlockState extends State<GenUiAccordionBlock> {
  final Set<int> _open = {};

  @override
  void initState() {
    super.initState();
    final raw = widget.spec['items'] ?? widget.spec['sections'];
    if (raw is List) {
      for (var i = 0; i < raw.length; i++) {
        final m = raw[i] is Map ? Map<String, dynamic>.from(raw[i]) : null;
        if (m != null && (m['open'] == true || m['expanded'] == true)) _open.add(i);
      }
      if (raw.isNotEmpty && (widget.spec['openFirst'] == true || widget.spec['firstOpen'] == true)) _open.add(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final raw = widget.spec['items'] ?? widget.spec['sections'];
    final items = raw is List ? gmaps(raw) : const <Map>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < items.length; i++)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.65)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() {
                    if (!_open.remove(i)) _open.add(i);
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            (gstr(items[i], 'title') ?? gstr(items[i], 'q') ?? gstr(items[i], 'question') ?? 'Item ${i + 1}').toString(),
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.3),
                          ),
                        ),
                        Icon(_open.contains(i) ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                            size: 19, color: scheme.onSurface.withValues(alpha: 0.55)),
                      ],
                    ),
                  ),
                ),
                if (_open.contains(i))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                    child: _body(context, items[i]),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _body(BuildContext context, Map item) {
    final nested = item['sections'];
    if (nested is List && nested.isNotEmpty) {
      final maps = gmaps(nested);
      if (maps.isNotEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final sec in maps)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: widget.builder(context, sec, widget.onPrompt, widget.depth + 1),
              ),
          ],
        );
      }
    }
    final text = (gstr(item, 'text') ?? gstr(item, 'a') ?? gstr(item, 'body') ?? gstr(item, 'answer') ?? '').toString();
    if (text.isEmpty) return const SizedBox.shrink();
    return Text(
      text,
      style: TextStyle(fontSize: 13, height: 1.4, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.82)),
    );
  }
}

// ---------------------------------------------------------------------------
// Diff
// ---------------------------------------------------------------------------

class GenUiDiffBlock extends StatelessWidget {
  const GenUiDiffBlock({super.key, required this.spec});
  final Map spec;

  List<(String, String)> _lines() {
    final lines = spec['lines'];
    if (lines is List) {
      return [for (final l in lines) (' ', '$l')];
    }
    final before = (gstr(spec, 'before') ?? spec['old'] ?? spec['a'] ?? '').toString();
    final after = (gstr(spec, 'after') ?? spec['new'] ?? spec['b'] ?? '').toString();
    if (before.isEmpty && after.isEmpty) {
      final text = (gstr(spec, 'text') ?? gstr(spec, 'diff') ?? gstr(spec, 'code') ?? '').toString();
      return [
        for (final l in const LineSplitter().convert(text)) (l.startsWith('+') || l.startsWith('-') || l.startsWith('@') ? l[0] : ' ', l.startsWith('+') || l.startsWith('-') || l.startsWith('@') ? l.substring(1) : l),
      ];
    }
    return simpleLineDiff(before, after);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final rows = _lines();
    if (rows.isEmpty) return const SizedBox.shrink();
    final added = rows.where((r) => r.$1 == '+').length;
    final removed = rows.where((r) => r.$1 == '-').length;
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
                Text(
                  (gstr(spec, 'filename') ?? 'diff').toString(),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.onSurface.withValues(alpha: 0.6)),
                ),
                const Spacer(),
                Text('+$added', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.success)),
                const SizedBox(width: 6),
                Text('-$removed', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.danger)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  tooltip: 'Copy code',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    final after = (gstr(spec, 'after') ?? gstr(spec, 'new') ?? rows.map((r) => r.$2).join('\n')).toString();
                    Clipboard.setData(ClipboardData(text: after));
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Copied')));
                  },
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in rows)
                  Container(
                    color: r.$1 == '+'
                        ? StudioColors.success.withValues(alpha: 0.14)
                        : r.$1 == '-'
                            ? StudioColors.danger.withValues(alpha: 0.13)
                            : (r.$1 == '@' ? StudioColors.info.withValues(alpha: 0.12) : null),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1.5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 12,
                          child: Text(
                            r.$1 == ' ' ? '' : r.$1,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: r.$1 == '+'
                                  ? StudioColors.success
                                  : r.$1 == '-'
                                      ? StudioColors.danger
                                      : StudioColors.info,
                            ),
                          ),
                        ),
                        Text(r.$2, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.4)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Line-level LCS diff, capped for huge inputs.
List<(String, String)> simpleLineDiff(String before, String after) {
  final a = const LineSplitter().convert(before);
  final b = const LineSplitter().convert(after);
  const cap = 220;
  final aa = a.length > cap ? [...a.take(cap), '… ${a.length - cap} more lines'] : a;
  final bb = b.length > cap ? [...b.take(cap), '… ${b.length - cap} more lines'] : b;
  final m = aa.length, n = bb.length;
  final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
  for (var i = m - 1; i >= 0; i--) {
    for (var j = n - 1; j >= 0; j--) {
      dp[i][j] = aa[i] == bb[j] ? dp[i + 1][j + 1] + 1 : math.max(dp[i + 1][j], dp[i][j + 1]);
    }
  }
  final out = <(String, String)>[];
  var i = 0, j = 0;
  while (i < m && j < n) {
    if (aa[i] == bb[j]) {
      out.add((' ', aa[i]));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      out.add(('-', aa[i]));
      i++;
    } else {
      out.add(('+', bb[j]));
      j++;
    }
  }
  while (i < m) {
    out.add(('-', aa[i++]));
  }
  while (j < n) {
    out.add(('+', bb[j++]));
  }
  return out;
}

// ---------------------------------------------------------------------------
// Image grid
// ---------------------------------------------------------------------------

class GenUiImageGridBlock extends StatelessWidget {
  const GenUiImageGridBlock({super.key, required this.spec});
  final Map spec;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final items = gmaps(spec['items'] ?? spec['images']);
    if (items.isEmpty) return const SizedBox.shrink();
    final cols = (_asNumLoose(spec['columns'] ?? spec['cols']) ?? 2).round().clamp(1, 4);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, c) {
      const gap = 8.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      final cacheW = (w * dpr).round().clamp(64, 1400);
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final it in items)
            SizedBox(
              width: w,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => showGenUiImage(context, (gstr(it, 'url') ?? gstr(it, 'src') ?? '').toString(),
                    caption: (gstr(it, 'caption') ?? gstr(it, 'title') ?? '').toString()),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: (gstr(it, 'url') ?? gstr(it, 'src') ?? '').toString().isEmpty
                            ? Container(color: scheme.onSurface.withValues(alpha: 0.05), child: const Icon(Icons.image_outlined))
                            : Image.network(
                                (gstr(it, 'url') ?? gstr(it, 'src'))!,
                                fit: BoxFit.cover,
                                cacheWidth: cacheW,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) => Container(
                                  color: scheme.onSurface.withValues(alpha: 0.05),
                                  child: const Icon(Icons.broken_image_outlined, size: 20),
                                ),
                                loadingBuilder: (ctx, child, p) =>
                                    p == null ? child : Container(color: scheme.onSurface.withValues(alpha: 0.04)),
                              ),
                      ),
                    ),
                    if ((gstr(it, 'caption') ?? gstr(it, 'title') ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          (gstr(it, 'caption') ?? gstr(it, 'title'))!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.65)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      );
    });
  }
}

// ---------------------------------------------------------------------------
// Carousel (swipeable cards)
// ---------------------------------------------------------------------------

class GenUiCarouselBlock extends StatefulWidget {
  const GenUiCarouselBlock({super.key, required this.spec, this.onPrompt});
  final Map spec;
  final ValueChanged<String>? onPrompt;

  @override
  State<GenUiCarouselBlock> createState() => _GenUiCarouselBlockState();
}

class _GenUiCarouselBlockState extends State<GenUiCarouselBlock> {
  int _page = 0;
  final PageController _pc = PageController();

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final items = gmaps(widget.spec['items'] ?? widget.spec['cards'] ?? widget.spec['slides']);
    if (items.isEmpty) return const SizedBox.shrink();
    final h = _asNumLoose(widget.spec['height']) ?? 170.0;
    final cacheW = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round().clamp(200, 1400);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: h,
          child: PageView.builder(
            controller: _pc,
            itemCount: items.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, i) {
              final it = items[i];
              final image = (gstr(it, 'image') ?? gstr(it, 'url') ?? '').toString();
              final title = (gstr(it, 'title') ?? '').toString();
              final text = (gstr(it, 'text') ?? gstr(it, 'body') ?? gstr(it, 'caption') ?? '').toString();
              final prompt = gstr(it, 'prompt');
              final url = gstr(it, 'link') ?? gstr(it, 'linkUrl');
              return Padding(
                padding: const EdgeInsets.only(right: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    if (prompt != null && prompt.isNotEmpty) widget.onPrompt?.call(prompt);
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.035),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (image.isNotEmpty)
                          Expanded(
                            child: Image.network(
                              image,
                              width: double.infinity,
                              fit: BoxFit.cover,
                              cacheWidth: cacheW,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => Container(
                                color: scheme.onSurface.withValues(alpha: 0.05),
                                child: const Icon(Icons.broken_image_outlined, size: 22),
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (title.isNotEmpty)
                                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                              if (text.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.72))),
                                ),
                              if ((prompt != null && prompt.isNotEmpty) || url != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(url != null ? Icons.open_in_new_rounded : Icons.arrow_forward_rounded, size: 13, color: scheme.primary),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          gstr(it, 'cta') ?? (url != null && url.isNotEmpty ? 'Open' : 'Ask'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.primary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              onPressed: _page == 0 ? null : () => _go(_page - 1),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            for (var i = 0; i < items.length; i++)
              Container(
                width: i == _page ? 14 : 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: i == _page ? scheme.primary : scheme.onSurface.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              onPressed: _page >= items.length - 1 ? null : () => _go(_page + 1),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
      ],
    );
  }

  void _go(int i) {
    final items = gmaps(widget.spec['items'] ?? widget.spec['cards'] ?? widget.spec['slides']);
    if (items.isEmpty) return;
    final target = i.clamp(0, items.length - 1);
    setState(() => _page = target);
    _pc.animateToPage(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }
}

// ---------------------------------------------------------------------------
// Heatmap (activity calendar)
// ---------------------------------------------------------------------------

class GenUiHeatmapBlock extends StatelessWidget {
  const GenUiHeatmapBlock({super.key, required this.spec});
  final Map spec;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final items = gmaps(spec['items'] ?? spec['data'] ?? spec['days']);
    final Map<String, double> byDay = {};
    for (final it in items) {
      final d = (gstr(it, 'date') ?? gstr(it, 'day') ?? '').toString();
      final v = _asNumLoose(it['value'] ?? it['count'] ?? it['level']) ?? 0;
      if (d.isNotEmpty) byDay[d.length >= 10 ? d.substring(0, 10) : d] = v;
    }
    if (byDay.isEmpty) return const SizedBox.shrink();
    final dates = byDay.keys.toList()..sort();
    var start = DateTime.tryParse(dates.first);
    var end = DateTime.tryParse(dates.last);
    if (start == null || end == null) return const SizedBox.shrink();
    final maxV = byDay.values.fold<double>(0, math.max);
    final total = byDay.values.fold<double>(0, (a, b) => a + b);
    // Align to the Sunday on/before start, and the Saturday on/after end.
    start = start.subtract(Duration(days: start.weekday % 7));
    end = end.add(Duration(days: 6 - end.weekday % 7));
    final days = end.difference(start).inDays + 1;
    final weeks = (days / 7).ceil();

    Color colorOf(double v) {
      if (v <= 0) return scheme.onSurface.withValues(alpha: 0.06);
      final t = maxV <= 0 ? 0.0 : (v / maxV).clamp(0.15, 1.0);
      return scheme.primary.withValues(alpha: 0.18 + 0.72 * t);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('${_fmtNum(total)} total', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            Text('${byDay.length} active days', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.6))),
            const Spacer(),
            Text(dates.first, style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45))),
            const SizedBox(width: 4),
            Icon(Icons.arrow_forward_rounded, size: 10, color: scheme.onSurface.withValues(alpha: 0.4)),
            const SizedBox(width: 4),
            Text(dates.last, style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45))),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(builder: (context, c) {
          const labelW = 16.0;
          final cell = ((c.maxWidth - labelW) / weeks).clamp(4.0, 14.0);
          final gap = 2.0;
          final gridH = 7 * (cell + gap);
          final contentW = weeks * (cell + gap);
          return SizedBox(
            height: gridH + 2,
            width: double.infinity,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: labelW,
                    child: Column(
                      children: [
                        for (var d = 0; d < 7; d++)
                          SizedBox(
                            height: cell + gap,
                            child: Text(
                              switch (d) { 1 => 'M', 3 => 'W', 5 => 'F', _ => '' },
                              style: TextStyle(fontSize: 8, color: scheme.onSurface.withValues(alpha: 0.4)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: contentW,
                    child: Wrap(
                      direction: Axis.vertical,
                      clipBehavior: Clip.none,
                      children: [
                        for (var w = 0; w < weeks; w++)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var d = 0; d < 7; d++)
                                Builder(builder: (context) {
                                  final date = start!.add(Duration(days: w * 7 + d));
                                  final key = date.toIso8601String().substring(0, 10);
                                  final v = byDay[key];
                                  return Padding(
                                    padding: EdgeInsets.only(right: gap, bottom: gap),
                                    child: Tooltip(
                                      message: '$key${v != null ? ' · ${_fmtNum(v)}' : ''}',
                                      child: Container(
                                        width: cell,
                                        height: cell,
                                        decoration: BoxDecoration(
                                          color: colorOf(v ?? 0),
                                          borderRadius: BorderRadius.circular(2.5),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Code (collapsible when long)
// ---------------------------------------------------------------------------

class GenUiCodeBlock extends StatefulWidget {
  const GenUiCodeBlock({super.key, required this.spec});
  final Map spec;

  @override
  State<GenUiCodeBlock> createState() => _GenUiCodeBlockState();
}

class _GenUiCodeBlockState extends State<GenUiCodeBlock> {
  bool _open = false;
  static const _limit = 18;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final lang = (gstr(widget.spec, 'language') ?? gstr(widget.spec, 'lang') ?? '').toString();
    final code = (gstr(widget.spec, 'code') ?? gstr(widget.spec, 'text') ?? '').toString();
    if (code.isEmpty) return const SizedBox.shrink();
    final lines = const LineSplitter().convert(code);
    final long = lines.length > _limit;
    final shown = (long && !_open) ? lines.take(_limit).join('\n') : code;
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
                Text(
                  lang.toUpperCase(),
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
                if (long)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text('${lines.length} lines', style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45))),
                  ),
                const Spacer(),
                if (long)
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                    onPressed: () => setState(() => _open = !_open),
                    child: Text(_open ? 'Collapse' : 'Show all', style: const TextStyle(fontSize: 12)),
                  ),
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
              shown,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}
