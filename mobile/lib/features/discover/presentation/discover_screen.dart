import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/coming_soon.dart';

/// Discover (prototype tab "Découvrir"): replays, documentaries, rooms,
/// talents. Placeholder until content APIs exist.
///
/// Product rules for when it is built: "J'aime" only on replays,
/// documentaries and rooms outside recitation; no counters on reciters, no
/// popularity rankings; minors never shown by face, talents anonymous.
class DiscoverScreen extends StatelessWidget {
  const DiscoverScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.discoverTitle)),
      body: ComingSoon(
        icon: Icons.explore_outlined,
        text: l10n.discoverPlaceholder,
        padding: const EdgeInsets.all(NafarSpacing.gutter),
      ),
    );
  }
}
