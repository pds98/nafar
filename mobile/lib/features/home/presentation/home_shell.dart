import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../watch/data/watch_repository.dart' show videoCameraProvider;

/// Bottom-navigation shell: Accueil (videos, search, +) · Live · Coran · Communauté · Moi.
///
/// Shell branches, in order: feed, live, events, community, Quran, me. Events (big events in a
/// hall, with requests and tickets) open from "Moi"; while there, "Moi" stays selected.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _feed = 0, _live = 1, _community = 3, _quran = 4, _me = 5;

  int get _selected => switch (navigationShell.currentIndex) {
        _feed => 0,
        _live => 1,
        _quran => 2,
        _community => 3,
        _ => 4,
      };

  void _go(int branch) => navigationShell.goBranch(
        branch,
        // Live always opens its list: its other pages are full screen, without this bar.
        initialLocation: branch == _live || branch == navigationShell.currentIndex,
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
          2 => _go(_quran),
          3 => _go(_community),
          _ => _go(_me),
        },
        destinations: <NavigationDestination>[
          NavigationDestination(
            key: const Key('nav-home'),
            icon: const Icon(Icons.play_circle_outline),
            selectedIcon: const Icon(Icons.play_circle),
            label: l10n.navHome,
          ),
          NavigationDestination(
            key: const Key('nav-live'),
            icon: const Icon(Icons.podcasts_outlined),
            selectedIcon: const Icon(Icons.podcasts),
            label: l10n.navLive,
          ),
          NavigationDestination(
            key: const Key('nav-quran'),
            icon: const Icon(Icons.menu_book_outlined),
            selectedIcon: const Icon(Icons.menu_book),
            label: l10n.navQuran,
          ),
          NavigationDestination(
            key: const Key('nav-community'),
            icon: const Icon(Icons.groups_outlined),
            selectedIcon: const Icon(Icons.groups),
            label: l10n.navDiscover,
          ),
          NavigationDestination(
            key: const Key('nav-me'),
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person),
            label: l10n.navMe,
          ),
        ],
      ),
    );
  }
}

/// Opens the camera at once (a browser only allows it straight from the tap), then the page to
/// describe the video and add it to Talents. Nothing happens when the person cancels. If the camera
/// cannot open, the page still does: a video can be chosen there.
Future<void> filmThenPost(BuildContext context) async {
  final film = ProviderScope.containerOf(context, listen: false).read(videoCameraProvider);
  try {
    final video = await film();
    if (video == null || !context.mounted) return;
    await context.push(Routes.watchPost, extra: video);
  } on Exception {
    if (context.mounted) await context.push(Routes.watchPost);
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
                key: const Key('create-film'),
                icon: Icons.videocam_outlined,
                title: l10n.filmTitle,
                subtitle: l10n.filmHint,
                onTap: () {
                  Navigator.pop(ctx);
                  filmThenPost(context);
                },
              ),
              const SizedBox(height: NafarSpacing.sm),
              _CreateChoice(
                key: const Key('create-video'),
                icon: Icons.video_library_outlined,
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
              const SizedBox(height: NafarSpacing.sm),
              _CreateChoice(
                key: const Key('create-contest'),
                icon: Icons.emoji_events_outlined,
                title: l10n.contestCreate,
                subtitle: l10n.contestCreateHint,
                onTap: () => open(Routes.watchNewContest),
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
