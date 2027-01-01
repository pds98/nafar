import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/tokens.dart';

/// Visible marker for features that are simulated in this MVP
/// (streaming, SMS, payments...).
class SimulatedBadge extends StatelessWidget {
  const SimulatedBadge({super.key, this.label, this.onDark = false});

  /// Light text over a picture or a dark card, where the grey could not be read.
  final bool onDark;

  final String? label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label ?? context.l10n.simulatedBadge,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: NafarSpacing.sm,
          vertical: 2,
        ),
        decoration: BoxDecoration(
          color: onDark ? const Color(0x99081A24) : NafarColors.simulatedBg,
          borderRadius: BorderRadius.circular(NafarRadius.pill),
          border: Border.all(color: onDark ? NafarColors.onStageMuted : NafarColors.simulated),
        ),
        child: Text(
          label ?? context.l10n.simulatedBadge,
          style: TextStyle(
            color: onDark ? NafarColors.onStage : NafarColors.simulated,
            fontSize: NafarTypography.sizeXs,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
