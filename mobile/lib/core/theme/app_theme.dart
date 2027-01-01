import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'tokens.dart';

/// Material 3 themes built from the published NAFAR palettes
/// (`light`, `dark`, `live`) — see [NafarPalette].
abstract final class AppTheme {
  static ThemeData light() => _build(NafarPalette.light);
  static ThemeData dark() => _build(NafarPalette.dark);

  /// Recitation stage / live screens.
  static ThemeData live() => _build(NafarPalette.live);

  static ThemeData _build(NafarPalette p) {
    final isLight = p.brightness == Brightness.light;
    final scheme = ColorScheme.fromSeed(
      seedColor: NafarBrand.emerald,
      brightness: p.brightness,
    ).copyWith(
      primary: p.accent,
      onPrimary: p.onAccent,
      secondary: NafarBrand.gold,
      onSecondary: NafarBrand.navy,
      tertiary: NafarBrand.emerald2,
      surface: p.surface,
      onSurface: p.ink,
      onSurfaceVariant: p.muted,
      surfaceContainerHighest: p.soft,
      error: NafarStatusColors.danger,
      outline: p.line,
      outlineVariant: p.line,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: p.brightness,
      colorScheme: scheme,
      fontFamily: NafarTypography.fontFamily,
      fontFamilyFallback: NafarTypography.fontFamilyFallback,
      materialTapTargetSize: MaterialTapTargetSize.padded, // >= 44/48 px
    );

    // Display font only for titles >= 22 px.
    const display = TextStyle(
      fontFamily: NafarTypography.displayFamily,
      fontWeight: FontWeight.w600,
    );
    final textTheme = base.textTheme
        .apply(
          bodyColor: p.ink,
          displayColor: p.ink,
          fontFamily: NafarTypography.fontFamily,
          fontFamilyFallback: NafarTypography.fontFamilyFallback,
        )
        .copyWith(
          displaySmall: display.copyWith(
            fontSize: NafarTypography.displaySize,
            height: NafarTypography.displayHeight,
            color: p.ink,
          ),
          headlineMedium: display.copyWith(
            fontSize: NafarTypography.displaySize,
            height: NafarTypography.displayHeight,
            color: p.ink,
          ),
          headlineSmall: display.copyWith(
            fontSize: NafarTypography.h2Size,
            height: NafarTypography.h2Height,
            color: p.ink,
          ),
          titleLarge: display.copyWith(
            fontSize: NafarTypography.displayMinSize,
            height: NafarTypography.h2Height,
            color: p.ink,
          ),
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontFamily: NafarTypography.fontFamily,
            fontWeight: FontWeight.w700,
            color: p.ink,
          ),
          bodyLarge: base.textTheme.bodyLarge?.copyWith(
            fontFamily: NafarTypography.fontFamily,
            fontSize: NafarTypography.bodySize,
            height: NafarTypography.bodyHeight,
            color: p.ink,
          ),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(
            fontFamily: NafarTypography.fontFamily,
            fontSize: NafarTypography.bodySize,
            height: NafarTypography.bodyHeight,
            color: p.ink,
          ),
          bodySmall: base.textTheme.bodySmall?.copyWith(
            fontFamily: NafarTypography.fontFamily,
            fontSize: NafarTypography.smallSize,
            height: NafarTypography.smallHeight,
            color: p.muted,
          ),
          labelSmall: base.textTheme.labelSmall?.copyWith(
            fontFamily: NafarTypography.fontFamily,
            fontSize: NafarTypography.labelSize,
            height: NafarTypography.labelHeight,
            fontWeight: FontWeight.w600,
          ),
        );

    const pill = StadiumBorder();
    final controlRadius = BorderRadius.circular(NafarRadius.control);

    return base.copyWith(
      scaffoldBackgroundColor: p.bg,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      dividerColor: p.line,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        constraints: const BoxConstraints(minHeight: NafarTouch.minTarget),
        border: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: BorderSide(color: p.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: BorderSide(color: p.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: BorderSide(color: p.accent, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          minimumSize: const Size(
            NafarTouch.primaryButton,
            NafarTouch.primaryButton,
          ),
          // Without a family, a button's text would fall back to the phone's font.
          textStyle: const TextStyle(
            fontFamily: NafarTypography.fontFamily,
            fontFamilyFallback: NafarTypography.fontFamilyFallback,
            fontWeight: FontWeight.w700,
          ),
          shape: pill,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: isLight ? NafarBrand.emerald : p.ink,
          minimumSize: const Size(NafarTouch.minTarget, NafarTouch.minTarget),
          side: BorderSide(color: isLight ? NafarBrand.emerald : p.muted),
          shape: pill,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: isLight ? NafarBrand.emerald : p.accent,
          minimumSize: const Size(NafarTouch.minTarget, NafarTouch.minTarget),
        ),
      ),
      // Off must be seen as a switch, not as an empty pale pill.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.onAccent : (isLight ? NafarBrand.emerald : p.ink)),
        trackOutlineColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.transparent : (isLight ? NafarBrand.emerald : p.muted)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(NafarTouch.minTarget, NafarTouch.minTarget),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.soft,
        shape: const StadiumBorder(),
        labelStyle: TextStyle(
          fontFamily: NafarTypography.fontFamily,
          fontFamilyFallback: NafarTypography.fontFamilyFallback,
          color: p.ink,
          fontWeight: FontWeight.w700,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: NafarTouch.navHeight,
        backgroundColor: p.surface,
        indicatorColor: p.soft,
        labelTextStyle: WidgetStatePropertyAll<TextStyle>(
          TextStyle(
            fontFamily: NafarTypography.fontFamily,
            fontFamilyFallback: NafarTypography.fontFamilyFallback,
            fontSize: NafarTypography.labelSize,
            fontWeight: FontWeight.w600,
            color: p.ink,
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(NafarRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isLight ? NafarBrand.emerald : p.surface,
        contentTextStyle: TextStyle(color: isLight ? NafarBrand.ivory : p.ink),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          // Calm zoom-fade between pages; iOS keeps its native swipe-back.
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
