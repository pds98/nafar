import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/coming_soon.dart';

/// Quran (prototype tab "Coran"). Placeholder: NO Quranic text is generated
/// or hard-coded. When built: validated text and recordings only, dedicated
/// font ([NafarTypography.quranVerse]), RTL, never truncated, verse number in
/// a gold circle, Hafs / Warsh reading badge on every text or audio screen.
class QuranScreen extends StatelessWidget {
  const QuranScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.quranTitle)),
      body: ComingSoon(
        icon: Icons.menu_book_outlined,
        text: l10n.quranPlaceholder,
        padding: const EdgeInsets.all(NafarSpacing.gutter),
      ),
    );
  }
}
