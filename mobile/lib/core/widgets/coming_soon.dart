import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/tokens.dart';

/// Neutral placeholder for prototype sections not backed by an API yet.
class ComingSoon extends StatelessWidget {
  const ComingSoon({
    super.key,
    required this.icon,
    required this.text,
    this.padding = EdgeInsets.zero,
  });

  final IconData icon;
  final String text;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 48, color: NafarColors.primary),
            const SizedBox(height: NafarSpacing.md),
            Chip(label: Text(context.l10n.comingSoon)),
            const SizedBox(height: NafarSpacing.md),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
