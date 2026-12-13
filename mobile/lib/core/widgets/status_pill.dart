import 'package:flutter/material.dart';

import '../theme/tokens.dart';

enum PillTone { neutral, success, warning, danger, info }

/// Small rounded status label. Colour is never the only signal: the text
/// always states the status.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.tone = PillTone.neutral,
  });

  final String label;
  final PillTone tone;

  (Color fg, Color bg) get _colors => switch (tone) {
        PillTone.success => (NafarColors.success, NafarColors.successBg),
        PillTone.warning => (NafarColors.warning, NafarColors.warningBg),
        PillTone.danger => (NafarColors.danger, NafarColors.dangerBg),
        PillTone.info => (NafarColors.info, NafarColors.infoBg),
        PillTone.neutral => (NafarColors.textMuted, NafarColors.neutralBg),
      };

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = _colors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: NafarSpacing.md,
        vertical: NafarSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(NafarRadius.pill),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: NafarTypography.sizeXs,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
