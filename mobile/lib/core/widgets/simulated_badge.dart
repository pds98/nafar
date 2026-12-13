import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/tokens.dart';

/// Visible marker for features that are simulated in this MVP
/// (streaming, SMS, payments...).
class SimulatedBadge extends StatelessWidget {
  const SimulatedBadge({super.key, this.label});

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
          color: NafarColors.simulatedBg,
          borderRadius: BorderRadius.circular(NafarRadius.pill),
          border: Border.all(color: NafarColors.simulated),
        ),
        child: Text(
          label ?? context.l10n.simulatedBadge,
          style: const TextStyle(
            color: NafarColors.simulated,
            fontSize: NafarTypography.sizeXs,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
