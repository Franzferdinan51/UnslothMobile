import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Liquid Glass is applied on iOS / iPadOS; Android keeps the flat Studio look
/// with a light gloss so both read as one app family.
bool get isGlassPlatform => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Translucent, blurred panel with a specular rim, a soft sheen and a gentle
/// lift — the Liquid Glass surface used for cards, bubbles, bars and sheets.
class GlassSurface extends StatelessWidget {
  final Widget? child;
  final double radius;
  final double blur;
  final EdgeInsetsGeometry? padding;
  final double tint;
  final Color? color;
  final bool shadow;
  final bool gloss;
  final VoidCallback? onTap;
  final Border? border;

  const GlassSurface({
    super.key,
    this.child,
    this.radius = 20,
    this.blur = 22,
    this.padding,
    this.tint = 0.62,
    this.color,
    this.shadow = true,
    this.gloss = true,
    this.onTap,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = BorderRadius.circular(radius);

    if (!isGlassPlatform) {
      // Flat Studio material with a whisper of gloss on the top edge.
      final body = Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: r,
          border: border ?? Border.all(color: scheme.outlineVariant),
          gradient: gloss
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.center,
                  colors: [
                    Colors.white.withValues(alpha: dark ? 0.05 : 0.35),
                    Colors.white.withValues(alpha: 0),
                  ],
                )
              : null,
        ),
        child: child,
      );
      return Material(
        color: color ?? scheme.surfaceContainer,
        borderRadius: r,
        child: InkWell(
          onTap: onTap,
          borderRadius: r,
          child: body,
        ),
      );
    }

    final base = (color ?? scheme.surface).withValues(alpha: tint);
    final top = Colors.white.withValues(alpha: dark ? 0.17 : 0.62);
    final bottom = Colors.white.withValues(alpha: dark ? 0.025 : 0.18);

    final glass = RepaintBoundary(
      child: ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Stack(
          // passthrough: when the parent gives tight size (grid tiles) the
          // glass fills it; when loose (chat bubbles) it hugs the content.
          fit: StackFit.passthrough,
          children: [
            Container(
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: r,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color.alphaBlend(top, base), Color.alphaBlend(bottom, base)],
                ),
              ),
              child: child,
            ),
            // Specular rim: light catches the top-left edge.
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: r,
                    border: border ??
                        Border.all(
                          color: Colors.white.withValues(alpha: dark ? 0.20 : 0.60),
                          width: 1,
                        ),
                  ),
                ),
              ),
            ),
            if (gloss)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: r,
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.center,
                        colors: [
                          Colors.white.withValues(alpha: dark ? 0.10 : 0.40),
                          Colors.white.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      ),
    );

    final shadowed = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.40 : 0.12),
                  blurRadius: 22,
                  offset: const Offset(0, 10),
                ),
                BoxShadow(
                  color: scheme.primary.withValues(alpha: dark ? 0.10 : 0.08),
                  blurRadius: 28,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: glass,
    );

    if (onTap == null) return shadowed;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: r,
        onTap: onTap,
        child: shadowed,
      ),
    );
  }
}

/// Soft coloured light behind the whole app so glass panels have something to
/// refract. Only painted on iOS; Android gets the plain background.
class AmbientBackdrop extends StatelessWidget {
  final Widget child;
  const AmbientBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!isGlassPlatform) return child;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final backdrop = RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surface,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                scheme.surface,
                Color.lerp(scheme.surface, scheme.surfaceContainerHigh, 0.55)!,
              ],
            ),
          ),
        ),
        Positioned(
          top: -150,
          left: -110,
          child: _Blob(color: scheme.primary.withValues(alpha: dark ? 0.36 : 0.22), size: 400),
        ),
        Positioned(
          top: 170,
          right: -150,
          child: _Blob(color: scheme.secondary.withValues(alpha: dark ? 0.30 : 0.18), size: 360),
        ),
          Positioned(
            bottom: -170,
            left: -70,
            child: _Blob(color: scheme.primary.withValues(alpha: dark ? 0.20 : 0.13), size: 340),
          ),
        ],
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [backdrop, child],
    );
  }
}

class _Blob extends StatelessWidget {
  final Color color;
  final double size;
  const _Blob({required this.color, required this.size});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}
