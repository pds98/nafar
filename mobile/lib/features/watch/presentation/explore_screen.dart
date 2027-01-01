import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import 'feed_screen.dart';
import 'watch_widgets.dart';

/// Explore: the team's selections, verified talents, young talents. In the team's order or by
/// name, never by popularity.
class ExploreScreen extends ConsumerWidget {
  const ExploreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final collections = ref.watch(collectionsProvider);
    final talents = ref.watch(verifiedCreatorsProvider).valueOrNull ?? const <Creator>[];
    return Scaffold(
      backgroundColor: NafarColors.stage,
      appBar: AppBar(
        backgroundColor: NafarColors.stage,
        foregroundColor: NafarBrand.ivory,
        title: Text(l10n.exploreTitle),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(collectionsProvider);
          ref.invalidate(verifiedCreatorsProvider);
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: NafarSpacing.xxl),
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.gutter, 0),
              child: Material(
                color: NafarColors.primary,
                borderRadius: BorderRadius.circular(NafarRadius.card),
                child: ListTile(
                  key: const Key('explore-tours'),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NafarRadius.card)),
                  leading: const Icon(Icons.map_outlined, color: NafarBrand.gold),
                  title: Text(l10n.exploreTours,
                      style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w800)),
                  subtitle: Text(l10n.exploreToursHint, style: const TextStyle(color: NafarColors.onStageMuted)),
                  trailing: const Icon(Icons.chevron_right, color: NafarBrand.ivory),
                  onTap: () => context.push(Routes.tours),
                ),
              ),
            ),
            if (talents.isNotEmpty) ...<Widget>[
              _Heading(l10n.exploreTalents),
              SizedBox(
                height: 104,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
                  itemCount: talents.length,
                  separatorBuilder: (_, __) => const SizedBox(width: NafarSpacing.lg),
                  itemBuilder: (_, i) {
                    final t = talents[i];
                    return InkWell(
                      key: Key('explore-talent-${t.userId}'),
                      onTap: () => context.push(Routes.watchCreator(t.userId)),
                      child: SizedBox(
                        width: 76,
                        child: Column(children: <Widget>[
                          InitialsAvatar(t.displayName, size: 64),
                          const SizedBox(height: 6),
                          Text(t.displayName.split(' ').first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: NafarBrand.ivory, fontSize: 12, fontWeight: FontWeight.w700)),
                        ]),
                      ),
                    );
                  },
                ),
              ),
            ],
            _YoungCard(onTap: () {
              ref.read(feedControllerProvider.notifier).load(filter: const FeedFilter(young: true));
              context.go(Routes.feed);
            }),
            collections.when(
              loading: () => const Padding(
                  padding: EdgeInsets.all(NafarSpacing.xl),
                  child: Center(child: CircularProgressIndicator(color: NafarBrand.gold))),
              error: (e, _) => Padding(padding: const EdgeInsets.all(NafarSpacing.gutter), child: WatchErrorText(e, onDark: true)),
              data: (cols) => cols.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(NafarSpacing.gutter),
                      child: Text(l10n.exploreNoSelections, style: const TextStyle(color: NafarColors.onStageMuted)),
                    )
                  : Column(children: <Widget>[for (final c in cols) _CollectionRow(collection: c)]),
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xl, NafarSpacing.gutter, NafarSpacing.md),
        child: Text(text,
            style: const TextStyle(
                fontFamily: NafarTypography.displayFamily,
                color: NafarBrand.ivory,
                fontSize: 24,
                fontWeight: FontWeight.w600)),
      );
}

class _YoungCard extends StatelessWidget {
  const _YoungCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xl, NafarSpacing.gutter, 0),
      child: Material(
        borderRadius: BorderRadius.circular(NafarRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('explore-young'),
          onTap: onTap,
          child: Ink(
            decoration: const BoxDecoration(gradient: recitalGradient),
            padding: const EdgeInsets.all(NafarSpacing.lg),
            child: Row(children: <Widget>[
              const Icon(Icons.auto_awesome, color: NafarBrand.gold, size: 32),
              const SizedBox(width: NafarSpacing.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(l10n.filterYoung,
                      style: const TextStyle(color: NafarBrand.ivory, fontSize: 16, fontWeight: FontWeight.w800)),
                  Text(l10n.filterYoungHint, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 13)),
                ]),
              ),
              const Icon(Icons.chevron_right, color: NafarBrand.ivory),
            ]),
          ),
        ),
      ),
    );
  }
}

class _CollectionRow extends StatelessWidget {
  const _CollectionRow({required this.collection});

  final ClipCollection collection;

  @override
  Widget build(BuildContext context) {
    final c = collection;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      _Heading(c.title),
      if (c.description.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.md),
          child: Text(c.description, style: const TextStyle(color: NafarColors.onStageMuted)),
        ),
      SizedBox(
        height: 210,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
          itemCount: c.preview.length,
          separatorBuilder: (_, __) => const SizedBox(width: NafarSpacing.sm),
          itemBuilder: (_, i) => SizedBox(
            width: 135,
            child: ClipThumb(
              clip: c.preview[i],
              onTap: () => context.push(Routes.watchCollection(c.id, start: i)),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// A clip tile: poster (or sound-only waves) with its title.
class ClipThumb extends StatelessWidget {
  const ClipThumb({super.key, required this.clip, required this.onTap});

  final WatchClip clip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final poster = clip.posterUrl;
    return InkWell(
      key: Key('thumb-${clip.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(NafarRadius.sm),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(NafarRadius.sm),
        child: Stack(fit: StackFit.expand, children: <Widget>[
          if (poster != null && !clip.audioOnly)
            Image.network(poster, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const DecoratedBox(decoration: BoxDecoration(gradient: recitalGradient)))
          else
            const DecoratedBox(decoration: BoxDecoration(gradient: recitalGradient)),
          if (clip.audioOnly) const Center(child: Icon(Icons.graphic_eq, color: NafarBrand.goldLight, size: 30)),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[Color(0x00050F15), Color(0xCC050F15)],
                stops: <double>[0.5, 1],
              ),
            ),
          ),
          PositionedDirectional(
            start: 8,
            end: 8,
            bottom: 8,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(clip.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: NafarBrand.ivory, fontSize: 12, fontWeight: FontWeight.w800)),
              Text(clip.authorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 11)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// A list of clips, full screen, swiped like the feed (a selection, a talent's videos, a shared link).
class ClipsPlayer extends ConsumerStatefulWidget {
  const ClipsPlayer({super.key, required this.source, this.initial = 0, this.title});

  final AutoDisposeStateNotifierProvider<FeedController, FeedState> source;
  final int initial;
  final String? title;

  @override
  ConsumerState<ClipsPlayer> createState() => _ClipsPlayerState();
}

class _Gone extends StatelessWidget {
  const _Gone();

  @override
  Widget build(BuildContext context) =>
      Text(context.l10n.errorNotFound, style: const TextStyle(color: NafarBrand.ivory));
}

class _ClipsPlayerState extends ConsumerState<ClipsPlayer> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _current = widget.initial;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(widget.source);
    return Scaffold(
      backgroundColor: NafarColors.stage,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: NafarBrand.ivory,
        leading: Navigator.of(context).canPop() ? null : const HomeButton(),
        title: widget.title == null ? null : Text(widget.title!),
      ),
      body: s.clips.isEmpty
          ? Center(
              child: s.loading
                  ? const CircularProgressIndicator(color: NafarBrand.gold)
                  : Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                      if (s.error != null) WatchErrorText(s.error!, onDark: true) else const _Gone(),
                      TextButton(
                        key: const Key('clip-gone-home'),
                        style: TextButton.styleFrom(foregroundColor: NafarBrand.gold),
                        onPressed: () => context.go(Routes.home),
                        child: Text(context.l10n.pageMissingHome),
                      ),
                    ]))
          : PageView.builder(
              controller: _pages,
              scrollDirection: Axis.vertical,
              itemCount: s.clips.length,
              onPageChanged: (i) => setState(() => _current = i),
              itemBuilder: (_, i) => ClipPage(clip: s.clips[i], active: i == _current, source: widget.source),
            ),
    );
  }
}
