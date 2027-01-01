import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../ui/glass.dart';

/// The Unsloth Studio mark — the official sloth logo tile.
class StudioMark extends StatelessWidget {
  final double size;
  final bool glow;
  const StudioMark({super.key, this.size = 56, this.glow = true});

  @override
  Widget build(BuildContext context) {
    final w = ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: Image.asset(
        'assets/branding/unsloth_logo.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    );
    if (!glow) return w;
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.24),
        boxShadow: [
          BoxShadow(
            color: primary.withValues(alpha: 0.30),
            blurRadius: size * 0.30,
            offset: Offset(0, size * 0.10),
          ),
        ],
      ),
      child: w,
    );
  }
}

class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final bool pulse;
  final IconData? icon;

  const StatusPill({super.key, required this.label, required this.color, this.pulse = false, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: context.isDark ? 0.07 : 0.28),
            color.withValues(alpha: 0.06),
          ],
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ] else ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? trailing;
  final Widget? action;

  const SectionHeader(this.title, {super.key, this.trailing, this.action});

  Widget? _trailingText(BuildContext context) {
    final t = trailing;
    if (t == null) return null;
    return Text(t, style: TextStyle(fontSize: 12, color: context.colors.onSurface.withValues(alpha: 0.5)));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: context.colors.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          ?_trailingText(context),
          ?action,
        ],
      ),
    );
  }
}

class StudioCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;

  const StudioCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.color,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final r = BorderRadius.circular(20);
    if (isGlassPlatform) {
      return GlassSurface(
        radius: 20,
        blur: 18,
        tint: 0.55,
        color: color,
        onTap: onTap,
        border: borderColor == null ? null : Border.all(color: borderColor!),
        child: Padding(padding: padding, child: child),
      );
    }
    return Material(
      color: color ?? scheme.surfaceContainer,
      borderRadius: r,
      child: InkWell(
        onTap: onTap,
        borderRadius: r,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: r,
            border: Border.all(color: borderColor ?? scheme.outlineVariant),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.center,
              colors: [
                Colors.white.withValues(alpha: context.isDark ? 0.05 : 0.32),
                Colors.white.withValues(alpha: 0),
              ],
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class KVRow extends StatelessWidget {
  final String label;
  final String value;
  final Widget? valueWidget;

  const KVRow(this.label, this.value, {super.key, this.valueWidget});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: context.colors.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          Expanded(
            child: valueWidget ??
                Text(
                  value,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
          ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.colors.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 30, color: context.colors.primary),
            ),
            const SizedBox(height: 14),
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, height: 1.4, color: context.colors.onSurface.withValues(alpha: 0.6)),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class ErrorBox extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const ErrorBox(this.message, {super.key, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: StudioColors.danger.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: StudioColors.danger.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded, color: StudioColors.danger, size: 19),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 13, height: 1.35, color: StudioColors.danger),
            ),
          ),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// Small progress bar used for loading models, training and disk usage.
class StudioBar extends StatelessWidget {
  final double value;
  final Color? color;
  final double height;

  const StudioBar({super.key, required this.value, this.color, this.height = 8});

  @override
  Widget build(BuildContext context) {
    final v = value.isNaN ? 0.0 : value.clamp(0.0, 1.0);
    final c = color ?? context.colors.primary;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Stack(
        children: [
          Container(height: height, color: context.colors.onSurface.withValues(alpha: 0.08)),
          FractionallySizedBox(
            widthFactor: v,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 320),
              height: height,
              decoration: BoxDecoration(
                color: c,
                borderRadius: BorderRadius.circular(height),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A single stat with label, big value and optional caption.
class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;
  final Color? color;
  final double? progress;

  const StatTile({
    super.key,
    required this.label,
    required this.value,
    this.caption,
    this.color,
    this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return StudioCard(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: context.colors.onSurface.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: color, height: 1.1),
          ),
          if (caption != null) ...[
            const SizedBox(height: 3),
            Text(
              caption!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: context.colors.onSurface.withValues(alpha: 0.5)),
            ),
          ],
          if (progress != null) ...[
            const SizedBox(height: 8),
            StudioBar(value: progress!, color: color, height: 6),
          ],
        ],
      ),
    );
  }
}

/// Lightweight line chart drawn with a CustomPainter (no chart dependency).
class SparkChart extends StatelessWidget {
  final List<double> values;
  final Color? color;
  final double height;
  final bool showDots;
  final bool smooth;
  final List<double>? secondary;

  const SparkChart({
    super.key,
    required this.values,
    this.color,
    this.height = 120,
    this.showDots = false,
    this.smooth = true,
    this.secondary,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.colors.primary;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SparkPainter(
            values: values,
            color: c,
            grid: context.colors.onSurface.withValues(alpha: 0.08),
            secondary: secondary,
            secondaryColor: StudioColors.warning,
            showDots: showDots,
            smooth: smooth,
          ),
        ),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  final List<double> values;
  final List<double>? secondary;
  final Color color;
  final Color secondaryColor;
  final Color grid;
  final bool showDots;
  final bool smooth;

  _SparkPainter({
    required this.values,
    required this.color,
    required this.grid,
    this.secondary,
    required this.secondaryColor,
    required this.showDots,
    required this.smooth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final all = [...values, ...(secondary ?? const <double>[])].where((v) => v.isFinite).toList();
    if (all.length < 2) return;
    var minV = all.reduce(math.min);
    var maxV = all.reduce(math.max);
    if ((maxV - minV).abs() < 1e-9) {
      maxV += 1;
      minV -= 1;
    }
    final pad = (maxV - minV) * 0.08;
    minV -= pad;
    maxV += pad;

    // Horizontal grid lines.
    final gp = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gp);
    }

    Offset point(int i, double v, int total) {
      final x = total <= 1 ? 0.0 : size.width * i / (total - 1);
      final y = size.height - ((v - minV) / (maxV - minV)) * size.height;
      return Offset(x, y);
    }

    void drawSeries(List<double> raw, Color c) {
      final data = raw.where((v) => v.isFinite).toList();
      if (data.length < 2) return;
      final pts = [for (var i = 0; i < data.length; i++) point(i, data[i], data.length)];
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      if (smooth) {
        for (var i = 0; i < pts.length - 1; i++) {
          final p0 = pts[i];
          final p1 = pts[i + 1];
          final midX = (p0.dx + p1.dx) / 2;
          path.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
        }
      } else {
        for (final p in pts.skip(1)) {
          path.lineTo(p.dx, p.dy);
        }
      }

      // Soft fill under the curve.
      final fill = Path.from(path)
        ..lineTo(pts.last.dx, size.height)
        ..lineTo(pts.first.dx, size.height)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c.withValues(alpha: 0.22), c.withValues(alpha: 0.0)],
          ).createShader(Offset.zero & size),
      );

      canvas.drawPath(
        path,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );

      if (showDots) {
        final dp = Paint()..color = c;
        for (final p in pts) {
          canvas.drawCircle(p, 2.2, dp);
        }
      }
      // Latest value marker.
      canvas.drawCircle(pts.last, 3.2, Paint()..color = c);
    }

    drawSeries(values, color);
    if (secondary != null && secondary!.length > 1) drawSeries(secondary!, secondaryColor);
  }

  static bool _sameNumbers(List<double>? a, List<double>? b) {
    if (identical(a, b)) {
      // In-place mutated lists: painter already holds same ref; force repaint only if equal length & contents snapshot differs.
      return false;
    }
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) =>
      !_sameNumbers(old.values, values) ||
      !_sameNumbers(old.secondary, secondary) ||
      old.color != color ||
      old.showDots != showDots ||
      old.smooth != smooth;
}

/// Time/date/number formatting helpers.
class Fmt {
  static String bytes(num b) {
    if (b <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var v = b.toDouble();
    var i = 0;
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return '${v.toStringAsFixed(v >= 10 || i == 0 ? 0 : 1)} ${units[i]}';
  }

  static String gb(num v) => '${v.toStringAsFixed(v >= 100 ? 0 : 1)} GB';

  static String pct(num v) => '${v.toStringAsFixed(v >= 10 ? 0 : 1)}%';

  static String duration(num seconds) {
    final s = seconds.round();
    if (s < 60) return '${s}s';
    if (s < 3600) return '${s ~/ 60}m ${s % 60}s';
    return '${s ~/ 3600}h ${(s % 3600) ~/ 60}m';
  }

  static String relTime(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inSeconds < 45) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }

  static String compact(num v) {
    if (v.abs() >= 1e9) return '${(v / 1e9).toStringAsFixed(1)}B';
    if (v.abs() >= 1e6) return '${(v / 1e6).toStringAsFixed(1)}M';
    if (v.abs() >= 1e3) return '${(v / 1e3).toStringAsFixed(1)}k';
    return v.toStringAsFixed(v.abs() < 10 ? 2 : 0);
  }

  static String sci(num? v) {
    if (v == null) return '—';
    if (v == 0) return '0';
    final exp = (math.log(v.abs()) / math.ln10).floor();
    final mant = v / math.pow(10, exp);
    return '${mant.toStringAsFixed(2)}e$exp';
  }
}

/// Shows a modal bottom sheet with a drag handle and scrollable content.
Future<T?> showStudioSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  /// Wrap the sheet body in a scroll view so it never overflows when the
  /// keyboard shrinks the available height (landscape phones especially).
  /// Only for Column-based sheets — not sheets that rely on Expanded/ListView.
  bool scroll = false,
}) {
  Widget body(BuildContext ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: scroll ? SingleChildScrollView(child: builder(ctx)) : builder(ctx),
      );
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    backgroundColor: isGlassPlatform ? Colors.transparent : null,
    elevation: isGlassPlatform ? 0 : null,
    builder: (ctx) {
      if (!isGlassPlatform) return body(ctx);
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: GlassSurface(
          radius: 30,
          blur: 34,
          tint: 0.82,
          child: body(ctx),
        ),
      );
    },
  );
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
