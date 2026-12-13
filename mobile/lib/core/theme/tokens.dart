import 'package:flutter/material.dart';

/// NAFAR design tokens v0.1 — mirror of the PUBLISHED token set
/// (`nafar/design/tokens.json`, also `admin/src/app/tokens.css`).
///
/// Do not invent values here: update from tokens.json when the design system
/// publishes a new version.
///
/// Rules carried by the tokens (tokens.json → rules):
/// * no animation, reaction or notification during a recitation;
/// * no popularity ranking, no like counters on reciters;
/// * Quranic text: dedicated font, RTL, verse number in a gold circle, never
///   truncated; a Hafs / Warsh reading badge on every text or audio screen;
/// * minors: never a face in a public thumbnail; talent profiles anonymous;
/// * contrast AA minimum; gold (#C9A45C) never as text on ivory (use emerald).
abstract final class NafarBrand {
  static const Color emerald = Color(0xFF073B32);
  static const Color emerald2 = Color(0xFF0A4A3F);
  static const Color gold = Color(0xFFC9A45C);
  static const Color goldLight = Color(0xFFE2C68B);
  static const Color ivory = Color(0xFFFAF8F1);
  static const Color navy = Color(0xFF081A24);
  static const Color sage = Color(0xFFDCE9E1);
}

/// `color.status`.
abstract final class NafarStatusColors {
  static const Color live = Color(0xFFE0574A);
  static const Color danger = Color(0xFFC0533F);
  static const Color success = Color(0xFF073B32);
}

/// One of the three published palettes: `light`, `dark`, `live`.
@immutable
class NafarPalette {
  const NafarPalette({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.line,
    required this.soft,
    required this.accent,
    required this.onAccent,
  });

  final Brightness brightness;
  final Color bg;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color line;
  final Color soft;
  final Color accent;
  final Color onAccent;

  /// `color.light`.
  static const NafarPalette light = NafarPalette(
    brightness: Brightness.light,
    bg: Color(0xFFFAF8F1),
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF0D2520),
    muted: Color(0xFF5A6B64),
    line: Color(0x1A073B32), // rgba(7,59,50,0.10)
    soft: Color(0xFFDCE9E1),
    accent: Color(0xFF073B32),
    onAccent: Color(0xFFFAF8F1),
  );

  /// `color.dark`.
  static const NafarPalette dark = NafarPalette(
    brightness: Brightness.dark,
    bg: Color(0xFF081A24),
    surface: Color(0xFF0F2430),
    ink: Color(0xFFEEF2EC),
    muted: Color(0xFF9DB1A9),
    line: Color(0x14FFFFFF), // rgba(255,255,255,0.08)
    soft: Color(0xFF12302E),
    accent: Color(0xFFC9A45C),
    onAccent: Color(0xFF081A24),
  );

  /// `color.live` (bg/surface) on top of the dark palette: used for the
  /// recitation stage and live screens.
  static const NafarPalette live = NafarPalette(
    brightness: Brightness.dark,
    bg: Color(0xFF050F15),
    surface: Color(0xFF0C1E27),
    ink: Color(0xFFEEF2EC),
    muted: Color(0xFF9DB1A9),
    line: Color(0x14FFFFFF),
    soft: Color(0xFF12302E),
    accent: Color(0xFFC9A45C),
    onAccent: Color(0xFF081A24),
  );
}

/// Legacy semantic names used across the app, mapped onto the published
/// LIGHT palette. Prefer [NafarPalette] / `Theme.of(context)` in new code.
abstract final class NafarColors {
  static const Color white = Color(0xFFFFFFFF);

  static const Color background = NafarBrand.ivory;
  static const Color surface = white;
  static const Color surfaceAlt = NafarBrand.sage;
  static const Color border = Color(0x1A073B32);
  static const Color text = Color(0xFF0D2520);
  static const Color textMuted = Color(0xFF5A6B64);
  static const Color ink = text;
  static const Color primary = NafarBrand.emerald;
  static const Color primaryStrong = NafarBrand.emerald;
  static const Color onPrimary = NafarBrand.ivory;

  /// Gold: backgrounds, icons, rings — never as text on ivory.
  static const Color accent = NafarBrand.gold;
  static const Color gold300 = NafarBrand.goldLight;
  static const Color green500 = NafarBrand.emerald2;
  static const Color green700 = NafarBrand.emerald;
  static const Color sand100 = NafarBrand.sage;
  static const Color sand300 = Color(0x33073B32);

  static const Color success = NafarStatusColors.success;
  static const Color successBg = NafarBrand.sage;
  static const Color danger = NafarStatusColors.danger;
  static const Color dangerBg = Color(0x1AC0533F);

  /// Not in tokens.json: dark amber for AA warning text on ivory.
  static const Color warning = Color(0xFF7A5A1E);
  static const Color warningBg = Color(0x2EC9A45C);
  static const Color info = NafarBrand.emerald2;
  static const Color infoBg = NafarBrand.sage;

  /// Not in tokens.json: marks simulated integrations (SMS, streaming).
  static const Color simulated = Color(0xFF5B4A8A);
  static const Color simulatedBg = Color(0x1A5B4A8A);
  static const Color neutralBg = NafarBrand.sage;

  /// Live / recitation stage background (`color.live.bg`).
  static const Color stage = Color(0xFF050F15);
  static const Color stageSurface = Color(0xFF0C1E27);
  static const Color onStage = Color(0xFFEEF2EC);
  static const Color onStageMuted = Color(0xFF9DB1A9);
}

/// `space` + a 4-pt scale for in-component spacing.
abstract final class NafarSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;

  /// `space.gutter` — horizontal page padding.
  static const double gutter = 20;

  /// `space.section`.
  static const double section = 28;

  /// `space.cardPad`.
  static const double cardPad = 16;

  /// `space.stack`.
  static const double stack = 12;
}

/// `radius`.
abstract final class NafarRadius {
  static const double chip = 999;
  static const double control = 18;
  static const double card = 24;
  static const double hero = 28;
  static const double sheet = 30;

  // Legacy aliases.
  static const double sm = 12;
  static const double md = control;
  static const double lg = card;
  static const double pill = chip;
}

/// `touch`.
abstract final class NafarTouch {
  /// Minimum touch target (all interactive elements).
  static const double minTarget = 44;
  static const double primaryButton = 48;
  static const double navHeight = 72;
}

/// `font` + `type` (size, line-height multiplier).
///
/// Fonts must be bundled (see pubspec.yaml `fonts:` / README); until then the
/// platform fallback is used.
abstract final class NafarTypography {
  /// UI text: Manrope 400–800.
  static const String fontFamily = 'Manrope';

  /// Display: Cormorant 600 — titles >= 22 px ONLY.
  static const String displayFamily = 'Cormorant';

  /// Quranic text: Amiri Quran → Amiri → Noto Naskh Arabic. RTL, never truncated.
  static const String quranFamily = 'Amiri Quran';
  static const List<String> quranFallback = <String>[
    'Amiri',
    'Noto Naskh Arabic',
    'serif',
  ];

  /// Arabic UI text: Amiri or Noto Naskh Arabic.
  static const List<String> fontFamilyFallback = <String>[
    'Amiri',
    'Noto Naskh Arabic',
    'Noto Sans Arabic',
    'Geeza Pro',
    'Roboto',
    'sans-serif',
  ];

  static const double displaySize = 32, displayHeight = 1.05;
  static const double h2Size = 24, h2Height = 1.1;
  static const double bodySize = 16, bodyHeight = 1.55;
  static const double smallSize = 13, smallHeight = 1.45;
  static const double labelSize = 11.5, labelHeight = 1.2;
  static const double quranVerseSize = 28, quranVerseHeight = 2.1;
  static const double quranHeroSize = 42, quranHeroHeight = 1.7;

  /// Minimum size at which [displayFamily] may be used.
  static const double displayMinSize = 22;

  // Legacy aliases.
  static const double sizeXs = labelSize;
  static const double sizeSm = smallSize;
  static const double sizeMd = bodySize;
  static const double sizeLg = 20;
  static const double sizeXl = h2Size;
  static const double size2xl = displaySize;
  static const double lineHeight = bodyHeight;

  /// Style for Quranic text (always pair with `TextDirection.rtl`, no
  /// `maxLines` / ellipsis).
  static const TextStyle quranVerse = TextStyle(
    fontFamily: quranFamily,
    fontFamilyFallback: quranFallback,
    fontSize: quranVerseSize,
    height: quranVerseHeight,
  );
}

/// `motion`. Every animation must go through [NafarMotion.of] so that
/// reduced motion (and recitation time) cut it to zero.
abstract final class NafarMotion {
  /// Fade-in: 350 ms ease + translateY 6 px.
  static const Duration fade = Duration(milliseconds: 350);
  static const double fadeOffset = 6;

  /// Bottom sheets: 300 ms ease.
  static const Duration sheet = Duration(milliseconds: 300);

  /// "Breathe" loop, audio-only mode only: 6 s ease-in-out.
  static const Duration breathe = Duration(seconds: 6);
  static const Curve curve = Curves.ease;
  static const Curve breatheCurve = Curves.easeInOut;

  /// Returns [d], or zero when the platform asks for reduced motion or when
  /// a recitation is in progress (no animation during a recitation).
  static Duration of(
    BuildContext context,
    Duration d, {
    bool duringRecitation = false,
  }) {
    if (duringRecitation) return Duration.zero;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return reduce ? Duration.zero : d;
  }
}

/// Legacy durations, now derived from [NafarMotion].
abstract final class NafarDurations {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = NafarMotion.sheet;
}
