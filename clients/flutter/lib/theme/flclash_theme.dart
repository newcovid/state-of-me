import 'package:material_ui/material_ui.dart';

import '../generated/contracts.dart';

enum ThemeModeOption {
  light('light', '浅色'),
  dark('dark', '深色'),
  pureBlack('pure_black', 'Pure Black');

  const ThemeModeOption(this.keyName, this.label);
  final String keyName;
  final String label;

  static ThemeModeOption fromString(String? value) {
    return ThemeModeOption.values.firstWhere(
      (item) => item.keyName == value || item.name == value,
      orElse: () => ThemeModeOption.dark,
    );
  }
}

enum SeedPreset {
  indigoSlate('indigo_slate', '钢青蓝'),
  tealMint('teal_mint', '松石绿'),
  violetBloom('violet_bloom', '鸢尾紫'),
  amberWarm('amber_warm', '琥珀金');

  const SeedPreset(this.keyName, this.label);
  final String keyName;
  final String label;

  Color get color {
    final seeds = flclashTokens['seeds'] as Map<String, Object?>? ?? const {};
    final raw = seeds[keyName] as String?;
    return FlClashTheme.parseColor(raw ?? '#235d91');
  }

  static SeedPreset fromString(String? value) {
    return SeedPreset.values.firstWhere(
      (item) => item.keyName == value || item.name == value,
      orElse: () => SeedPreset.indigoSlate,
    );
  }
}

@immutable
class FlClashColors extends ThemeExtension<FlClashColors> {
  const FlClashColors({
    required this.bg,
    required this.cardSurface,
    required this.cardSurfaceElevated,
    required this.fg,
    required this.fgMuted,
    required this.border,
    required this.primary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.success,
    required this.warning,
    required this.error,
    required this.cardRadius,
    required this.heroRadius,
    required this.chipRadius,
    required this.borderWidth,
    required this.bentoGap,
    required this.isPureBlack,
  });

  final Color bg;
  final Color cardSurface;
  final Color cardSurfaceElevated;
  final Color fg;
  final Color fgMuted;
  final Color border;
  final Color primary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color success;
  final Color warning;
  final Color error;
  final double cardRadius;
  final double heroRadius;
  final double chipRadius;
  final double borderWidth;
  final double bentoGap;
  final bool isPureBlack;

  factory FlClashColors.fromTokens(
    ThemeModeOption mode, {
    ColorScheme? overrideScheme,
  }) {
    final modes = flclashTokens['modes'] as Map<String, Object?>? ?? const {};
    final modeMap =
        modes[mode.keyName] as Map<String, Object?>? ?? const <String, Object?>{};
    final geom = flclashTokens['geometry'] as Map<String, Object?>? ?? const {};

    final basePrimary =
        overrideScheme?.primary ??
        FlClashTheme.parseColor(modeMap['primary'] as String? ?? '#235d91');
    final baseContainer =
        overrideScheme?.primaryContainer ??
        FlClashTheme.parseColor(
          modeMap['primary_container'] as String? ?? '#1d3c5c',
        );
    final baseOnContainer =
        overrideScheme?.onPrimaryContainer ??
        FlClashTheme.parseColor(
          modeMap['on_primary_container'] as String? ?? '#d8e7f6',
        );

    return FlClashColors(
      bg: mode == ThemeModeOption.pureBlack
          ? const Color(0xFF000000)
          : FlClashTheme.parseColor(modeMap['bg'] as String? ?? '#0f141b'),
      cardSurface: mode == ThemeModeOption.pureBlack
          ? const Color(0xFF0A0A0C)
          : FlClashTheme.parseColor(
              modeMap['card_surface'] as String? ?? '#171f29',
            ),
      cardSurfaceElevated: mode == ThemeModeOption.pureBlack
          ? const Color(0xFF141418)
          : FlClashTheme.parseColor(
              modeMap['card_surface_elevated'] as String? ?? '#1e2836',
            ),
      fg: FlClashTheme.parseColor(modeMap['fg'] as String? ?? '#e6edf5'),
      fgMuted: FlClashTheme.parseColor(
        modeMap['fg_muted'] as String? ?? '#94a7bc',
      ),
      border: mode == ThemeModeOption.pureBlack
          ? const Color.fromRGBO(255, 255, 255, 0.12)
          : FlClashTheme.parseColor(
              modeMap['border'] as String? ?? 'rgba(230, 237, 245, 0.12)',
            ),
      primary: basePrimary,
      primaryContainer: baseContainer,
      onPrimaryContainer: baseOnContainer,
      success: FlClashTheme.parseColor(
        modeMap['success'] as String? ?? '#4ade80',
      ),
      warning: FlClashTheme.parseColor(
        modeMap['warning'] as String? ?? '#fbbf24',
      ),
      error: FlClashTheme.parseColor(modeMap['error'] as String? ?? '#f87171'),
      cardRadius: ((geom['card_radius'] as num?) ?? 18).toDouble(),
      heroRadius: ((geom['hero_radius'] as num?) ?? 20).toDouble(),
      chipRadius: ((geom['chip_radius'] as num?) ?? 999).toDouble(),
      borderWidth: ((geom['border_width'] as num?) ?? 1).toDouble(),
      bentoGap: ((geom['bento_gap'] as num?) ?? 12).toDouble(),
      isPureBlack: mode == ThemeModeOption.pureBlack,
    );
  }

  @override
  FlClashColors copyWith({
    Color? bg,
    Color? cardSurface,
    Color? cardSurfaceElevated,
    Color? fg,
    Color? fgMuted,
    Color? border,
    Color? primary,
    Color? primaryContainer,
    Color? onPrimaryContainer,
    Color? success,
    Color? warning,
    Color? error,
    double? cardRadius,
    double? heroRadius,
    double? chipRadius,
    double? borderWidth,
    double? bentoGap,
    bool? isPureBlack,
  }) {
    return FlClashColors(
      bg: bg ?? this.bg,
      cardSurface: cardSurface ?? this.cardSurface,
      cardSurfaceElevated: cardSurfaceElevated ?? this.cardSurfaceElevated,
      fg: fg ?? this.fg,
      fgMuted: fgMuted ?? this.fgMuted,
      border: border ?? this.border,
      primary: primary ?? this.primary,
      primaryContainer: primaryContainer ?? this.primaryContainer,
      onPrimaryContainer: onPrimaryContainer ?? this.onPrimaryContainer,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
      cardRadius: cardRadius ?? this.cardRadius,
      heroRadius: heroRadius ?? this.heroRadius,
      chipRadius: chipRadius ?? this.chipRadius,
      borderWidth: borderWidth ?? this.borderWidth,
      bentoGap: bentoGap ?? this.bentoGap,
      isPureBlack: isPureBlack ?? this.isPureBlack,
    );
  }

  @override
  FlClashColors lerp(covariant ThemeExtension<FlClashColors>? other, double t) {
    if (other is! FlClashColors) return this;
    return FlClashColors(
      bg: Color.lerp(bg, other.bg, t)!,
      cardSurface: Color.lerp(cardSurface, other.cardSurface, t)!,
      cardSurfaceElevated:
          Color.lerp(cardSurfaceElevated, other.cardSurfaceElevated, t)!,
      fg: Color.lerp(fg, other.fg, t)!,
      fgMuted: Color.lerp(fgMuted, other.fgMuted, t)!,
      border: Color.lerp(border, other.border, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      primaryContainer:
          Color.lerp(primaryContainer, other.primaryContainer, t)!,
      onPrimaryContainer:
          Color.lerp(onPrimaryContainer, other.onPrimaryContainer, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
      cardRadius: cardRadius,
      heroRadius: heroRadius,
      chipRadius: chipRadius,
      borderWidth: borderWidth,
      bentoGap: bentoGap,
      isPureBlack: t < 0.5 ? isPureBlack : other.isPureBlack,
    );
  }
}

class FlClashTheme {
  FlClashTheme._();

  static Color parseColor(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('#')) {
      final hex = trimmed.substring(1);
      if (hex.length == 6) {
        return Color(int.parse('FF$hex', radix: 16));
      }
      if (hex.length == 8) {
        return Color(int.parse(hex, radix: 16));
      }
    }
    final rgbaMatch = RegExp(
      r'^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*([0-9.]+))?\s*\)$',
    ).firstMatch(trimmed);
    if (rgbaMatch != null) {
      final r = int.parse(rgbaMatch.group(1)!).clamp(0, 255);
      final g = int.parse(rgbaMatch.group(2)!).clamp(0, 255);
      final b = int.parse(rgbaMatch.group(3)!).clamp(0, 255);
      final a = double.tryParse(rgbaMatch.group(4) ?? '1') ?? 1.0;
      return Color.fromRGBO(r, g, b, a.clamp(0.0, 1.0));
    }
    return const Color(0xFF235D91);
  }

  static FlClashColors of(BuildContext context) {
    return Theme.of(context).extension<FlClashColors>() ??
        FlClashColors.fromTokens(ThemeModeOption.dark);
  }

  static ThemeData build({
    required ThemeModeOption mode,
    required SeedPreset preset,
    ColorScheme? dynamicLight,
    ColorScheme? dynamicDark,
    bool useDynamicColor = false,
  }) {
    final brightness =
        mode == ThemeModeOption.light ? Brightness.light : Brightness.dark;
    final dynamicScheme =
        brightness == Brightness.light ? dynamicLight : dynamicDark;

    final seedScheme = (useDynamicColor && dynamicScheme != null)
        ? dynamicScheme
        : ColorScheme.fromSeed(
            seedColor: preset.color,
            brightness: brightness,
          );

    final tokens = FlClashColors.fromTokens(mode, overrideScheme: seedScheme);

    final effectiveScheme = switch (mode) {
      ThemeModeOption.pureBlack => seedScheme.copyWith(
        surface: const Color(0xFF000000),
        surfaceContainerLowest: const Color(0xFF000000),
        surfaceContainerLow: const Color(0xFF0A0A0C),
        surfaceContainer: const Color(0xFF0A0A0C),
        surfaceContainerHigh: const Color(0xFF141418),
        surfaceContainerHighest: const Color(0xFF141418),
        onSurface: tokens.fg,
        onSurfaceVariant: tokens.fgMuted,
        outlineVariant: tokens.border,
      ),
      ThemeModeOption.dark => seedScheme.copyWith(
        surface: tokens.bg,
        surfaceContainerLowest: tokens.bg,
        surfaceContainerLow: tokens.cardSurface,
        surfaceContainer: tokens.cardSurface,
        surfaceContainerHigh: tokens.cardSurfaceElevated,
        surfaceContainerHighest: tokens.cardSurfaceElevated,
        onSurface: tokens.fg,
        onSurfaceVariant: tokens.fgMuted,
        outlineVariant: tokens.border,
      ),
      ThemeModeOption.light => seedScheme.copyWith(
        surface: tokens.bg,
        surfaceContainerLowest: tokens.cardSurface,
        surfaceContainerLow: tokens.cardSurface,
        surfaceContainer: tokens.cardSurface,
        surfaceContainerHigh: tokens.cardSurfaceElevated,
        surfaceContainerHighest: tokens.cardSurfaceElevated,
        onSurface: tokens.fg,
        onSurfaceVariant: tokens.fgMuted,
        outlineVariant: tokens.border,
      ),
    };

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: effectiveScheme,
      scaffoldBackgroundColor: tokens.bg,
      cardColor: tokens.cardSurface,
      dividerColor: tokens.border,
      extensions: <ThemeExtension<dynamic>>[tokens],
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.bg,
        foregroundColor: tokens.fg,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: tokens.cardSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: tokens.border, width: tokens.borderWidth),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor:
            mode == ThemeModeOption.pureBlack
                ? const Color(0xFF0A0A0C)
                : tokens.cardSurface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: effectiveScheme.primaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        height: 68,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor:
            mode == ThemeModeOption.pureBlack
                ? const Color(0xFF000000)
                : tokens.bg,
        indicatorColor: effectiveScheme.primaryContainer,
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.chipRadius),
        ),
        side: BorderSide(color: tokens.border, width: tokens.borderWidth),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.cardSurfaceElevated.withValues(alpha: 0.7),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: tokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: tokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: effectiveScheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor:
            mode == ThemeModeOption.pureBlack
                ? const Color(0xFF0A0A0C)
                : tokens.cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.heroRadius),
          side: BorderSide(color: tokens.border),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor:
            mode == ThemeModeOption.pureBlack
                ? const Color(0xFF0A0A0C)
                : tokens.cardSurface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );
  }
}
