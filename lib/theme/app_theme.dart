import 'package:flutter/material.dart';

/// A colour palette in the spirit of Unsloth Studio's themes.
class StudioPalette {
  final String id;
  final String name;
  final Color seed;
  final Color darkSeed;
  final Color lightPrimary;
  final Color darkPrimary;
  final Color swatch;

  const StudioPalette({
    required this.id,
    required this.name,
    required this.seed,
    required this.darkSeed,
    required this.lightPrimary,
    required this.darkPrimary,
    required this.swatch,
  });
}

const studioPalettes = <StudioPalette>[
  StudioPalette(
    id: 'standard',
    name: 'Unsloth',
    seed: Color(0xFF17B88B),
    darkSeed: Color(0xFF17B88B),
    lightPrimary: Color(0xFF0F9B7E),
    darkPrimary: Color(0xFF17B88B),
    swatch: Color(0xFF17B88B),
  ),
  StudioPalette(
    id: 'matcha',
    name: 'Matcha',
    seed: Color(0xFF6E9F4E),
    darkSeed: Color(0xFF8FBF6A),
    lightPrimary: Color(0xFF5C8A3E),
    darkPrimary: Color(0xFF8FBF6A),
    swatch: Color(0xFF6E9F4E),
  ),
  StudioPalette(
    id: 'mint',
    name: 'Mint',
    seed: Color(0xFF4FC3A1),
    darkSeed: Color(0xFF5FD3B0),
    lightPrimary: Color(0xFF3AA88A),
    darkPrimary: Color(0xFF5FD3B0),
    swatch: Color(0xFF4FC3A1),
  ),
  StudioPalette(
    id: 'blueberry',
    name: 'Blueberry',
    seed: Color(0xFF4C6EF5),
    darkSeed: Color(0xFF7B93FF),
    lightPrimary: Color(0xFF3B5BDB),
    darkPrimary: Color(0xFF7B93FF),
    swatch: Color(0xFF4C6EF5),
  ),
  StudioPalette(
    id: 'tangerine',
    name: 'Tangerine',
    seed: Color(0xFFE8590C),
    darkSeed: Color(0xFFFF8A3D),
    lightPrimary: Color(0xFFD9480F),
    darkPrimary: Color(0xFFFF8A3D),
    swatch: Color(0xFFE8590C),
  ),
  StudioPalette(
    id: 'honey',
    name: 'Honey',
    seed: Color(0xFFD09A00),
    darkSeed: Color(0xFFE8B33A),
    lightPrimary: Color(0xFFB8860B),
    darkPrimary: Color(0xFFE8B33A),
    swatch: Color(0xFFD09A00),
  ),
  StudioPalette(
    id: 'plum',
    name: 'Plum',
    seed: Color(0xFF8E4EC6),
    darkSeed: Color(0xFFB07CE0),
    lightPrimary: Color(0xFF7B3FB0),
    darkPrimary: Color(0xFFB07CE0),
    swatch: Color(0xFF8E4EC6),
  ),
  StudioPalette(
    id: 'cotton-candy',
    name: 'Cotton Candy',
    seed: Color(0xFFE86FB0),
    darkSeed: Color(0xFFF08CC4),
    lightPrimary: Color(0xFFD4559A),
    darkPrimary: Color(0xFFF08CC4),
    swatch: Color(0xFFE86FB0),
  ),
  StudioPalette(
    id: 'espresso',
    name: 'Espresso',
    seed: Color(0xFF8D5B3F),
    darkSeed: Color(0xFFB08063),
    lightPrimary: Color(0xFF7A4B31),
    darkPrimary: Color(0xFFB08063),
    swatch: Color(0xFF8D5B3F),
  ),
  StudioPalette(
    id: 'licorice',
    name: 'Licorice',
    seed: Color(0xFF5C5F66),
    darkSeed: Color(0xFF9AA0A6),
    lightPrimary: Color(0xFF4B4E55),
    darkPrimary: Color(0xFF9AA0A6),
    swatch: Color(0xFF5C5F66),
  ),
];

StudioPalette paletteById(String? id) => studioPalettes.firstWhere(
      (p) => p.id == id,
      orElse: () => studioPalettes.first,
    );

/// Builds the Studio theme. Light: warm white #fefefd. Dark: #181818.
ThemeData buildStudioTheme({
  required Brightness brightness,
  required StudioPalette palette,
}) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: dark ? palette.darkSeed : palette.seed,
    brightness: brightness,
  ).copyWith(
    primary: dark ? palette.darkPrimary : palette.lightPrimary,
    onPrimary: dark && palette.darkPrimary.computeLuminance() > 0.6
        ? const Color(0xFF0A0A0A)
        : Colors.white,
    surface: dark ? const Color(0xFF181818) : const Color(0xFFFEFEFD),
    onSurface: dark ? const Color(0xFFEDEDED) : const Color(0xFF1A1A1A),
    surfaceContainerLowest: dark ? const Color(0xFF121212) : const Color(0xFFF6F6F4),
    surfaceContainerLow: dark ? const Color(0xFF1C1C1C) : const Color(0xFFF1F1EF),
    surfaceContainer: dark ? const Color(0xFF202020) : const Color(0xFFFFFFFF),
    surfaceContainerHigh: dark ? const Color(0xFF262626) : const Color(0xFFF7F7F6),
    surfaceContainerHighest: dark ? const Color(0xFF2D2D2D) : const Color(0xFFEAEAE8),
    outlineVariant: dark ? const Color(0xFF2E2E2E) : const Color(0xFFE4E4E1),
    outline: dark ? const Color(0xFF555555) : const Color(0xFFBFBFBC),
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xFF181818) : const Color(0xFFFEFEFD),
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.comfortable,
  );

  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF181818) : const Color(0xFFFEFEFD),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: scheme.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: dark ? const Color(0xFF202020) : Colors.white,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF222222) : const Color(0xFFF4F4F2),
      hintStyle: TextStyle(color: scheme.onSurface.withValues(alpha: 0.42)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? const Color(0xFF242424) : const Color(0xFFF2F2F0),
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF1C1C1C) : const Color(0xFFFEFEFD),
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: dark ? 0.22 : 0.16),
      elevation: 0,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11.5,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? scheme.onSurface
              : scheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 23,
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurface.withValues(alpha: 0.62),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF2B2B2B) : const Color(0xFF2C2C2C),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.all(12),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? const Color(0xFF1D1D1D) : const Color(0xFFFEFEFD),
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      showDragHandle: true,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? const Color(0xFF1F1F1F) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      iconColor: scheme.onSurface.withValues(alpha: 0.7),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(11))),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? scheme.onPrimary : null,
      ),
    ),
  );
}

/// Semantic colours shared across screens.
class StudioColors {
  static const success = Color(0xFF22C55E);
  static const warning = Color(0xFFF59E0B);
  static const danger = Color(0xFFEF4444);
  static const info = Color(0xFF3B82F6);
}

extension ThemeX on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  TextTheme get text => Theme.of(this).textTheme;
}
