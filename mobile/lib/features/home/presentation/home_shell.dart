import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';

/// Bottom-navigation shell: Accueil (videos) · Live · + · Événements · Moi.
///
/// Shell branches, in order: feed, live, events, community, Quran, me.
/// Community and Quran open from "Moi"; while there, "Moi" stays selected.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _feed = 0, _live = 1, _events = 2, _me = 5;

  int get _selected => switch (navigationShell.currentIndex) {
        _feed => 0,
        _live => 1,
        _events => 3,
        _ => 4,
      };

  void _go(int branch) => navigationShell.goBranch(
        branch,
        initialLocation: branch == navigationShell.currentIndex,
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected,
        onDestinationSelected: (i) => switch (i) {
          0 => _go(_feed),
          1 => _go(_live),
          2 => showCreateSheet(context),
          3 => _go(_events),
          _ => _go(_me),
        },
        destinations: <NavigationDestination>[
          NavigationDestination(
            icon: const Icon(Icons.play_circle_outline),
            selectedIcon: const Icon(Icons.play_circle),
            label: l10n.navHome,
          ),
          NavigationDestination(
            icon: const Icon(Icons.podcasts_outlined),
            selectedIcon: const Icon(Icons.podcasts),
            label: l10n.navLive,
          ),
          NavigationDestination(
            key: const Key('nav-create'),
            icon: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: NafarBrand.emerald,
                borderRadius: BorderRadius.circular(NafarRadius.chip),
              ),
              child: const Icon(Icons.add, color: NafarBrand.gold),
            ),
            label: l10n.navCreate,
          ),
          NavigationDestination(
            icon: const Icon(Icons.event_outlined),
            selectedIcon: const Icon(Icons.event),
            label: l10n.navEvents,
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person),
            label: l10n.navMySpace,
          ),
        ],
      ),
    );
  }
}

/// The "+" button: post a recitation video or start a recital.
Future<void> showCreateSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final l10n = ctx.l10n;
        void open(String route) {
          Navigator.pop(ctx);
          context.push(route);
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              _CreateChoice(
                key: const Key('create-video'),
                icon: Icons.video_call_outlined,
                title: l10n.createVideo,
                subtitle: l10n.createVideoHint,
                onTap: () => open(Routes.watchPost),
              ),
              const SizedBox(height: NafarSpacing.sm),
              _CreateChoice(
                key: const Key('create-recital'),
                icon: Icons.podcasts,
                title: l10n.createRecital,
                subtitle: l10n.createRecitalHint,
                onTap: () => open(Routes.watchNewRecital),
              ),
            ]),
          ),
        );
      },
    );

class _CreateChoice extends StatelessWidget {
  const _CreateChoice({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: NafarColors.surfaceAlt,
        borderRadius: BorderRadius.circular(NafarRadius.card),
        child: ListTile(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(NafarRadius.card)),
          contentPadding: const EdgeInsets.symmetric(
              horizontal: NafarSpacing.lg, vertical: NafarSpacing.xs),
          leading: CircleAvatar(
            backgroundColor: NafarBrand.emerald,
            foregroundColor: NafarBrand.gold,
            child: Icon(icon),
          ),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(subtitle),
          onTap: onTap,
        ),
      );
}
