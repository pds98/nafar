import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/coming_soon.dart';
import 'nearby_centres.dart';

/// Discover (prototype tab "Découvrir"): centres near a chosen city, then
/// replays, documentaries, rooms and talents (placeholder until content APIs
/// exist).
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
      body: ListView(
        padding: const EdgeInsets.all(NafarSpacing.gutter),
        children: <Widget>[
          const NearbyCentres(),
          const SizedBox(height: NafarSpacing.xl),
          ComingSoon(
            icon: Icons.explore_outlined,
            text: l10n.discoverPlaceholder,
          ),
        ],
      ),
    );
  }
}
