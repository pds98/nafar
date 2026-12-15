import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import '../data/watch_repository.dart';
import 'feed_screen.dart';
import 'live_hub_screen.dart';
import 'watch_widgets.dart';

/// A talent's page: who they are, how they were discovered, their videos and
/// their coming recitals. No ranking, no score: just the person and the work.
class CreatorScreen extends ConsumerWidget {
  const CreatorScreen({super.key, required this.userId});

  final String userId;

  Future<void> _editBio(BuildContext context, WidgetRef ref, Creator c) async {
    final l10n = context.l10n;
    final text = TextEditingController(text: c.bio);
    final bio = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.creatorEditBio),
        content: TextField(
          key: const Key('creator-bio-field'),
          controller: text,
          maxLength: 600,
          maxLines: 4,
          autofocus: true,
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, text.text), child: Text(l10n.regieSave)),
        ],
      ),
    );
    text.dispose();
    if (bio == null) return;
    await ref.read(watchRepositoryProvider).updateMyBio(bio);
    ref.invalidate(creatorProvider(userId));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final creator = ref.watch(creatorProvider(userId));
    final clips = ref.watch(creatorFeedProvider(userId));
    final recitals = ref.watch(openRecitalsProvider).valueOrNull ?? const <Recital>[];
    final theirs = recitals.where((r) => r.hostId == userId).toList();
    return Scaffold(
      appBar: AppBar(title: Text(creator.valueOrNull?.displayName ?? '')),
      body: creator.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: WatchErrorText(e)),
        data: (c) => CustomScrollView(slivers: <Widget>[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(NafarSpacing.gutter),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Row(children: <Widget>[
                  InitialsAvatar(c.displayName, size: 72),
                  const SizedBox(width: NafarSpacing.lg),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                      Row(children: <Widget>[
                        Flexible(
                          child: Text(c.displayName,
                              style: Theme.of(context).textTheme.titleLarge, overflow: TextOverflow.ellipsis),
                        ),
                        if (c.verified) ...<Widget>[
                          const SizedBox(width: NafarSpacing.xs),
                          Tooltip(
                            message: l10n.watchVerified,
                            child: const Icon(Icons.verified, size: 18, color: NafarBrand.gold),
                          ),
                        ],
                      ]),
                      if (c.region.isNotEmpty) Text(c.region, style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: NafarSpacing.xs),
                      Text(l10n.creatorStats(c.followers, c.clips), key: const Key('creator-stats')),
                    ]),
                  ),
                ]),
                if (c.discoveredNote.isNotEmpty) ...<Widget>[
                  const SizedBox(height: NafarSpacing.md),
                  Container(
                    key: const Key('creator-discovered'),
                    padding: const EdgeInsets.all(NafarSpacing.md),
                    decoration: BoxDecoration(
                      color: NafarColors.warningBg,
                      borderRadius: BorderRadius.circular(NafarRadius.control),
                    ),
                    child: Row(children: <Widget>[
                      const Icon(Icons.auto_awesome, color: NafarBrand.gold, size: 18),
                      const SizedBox(width: NafarSpacing.sm),
                      Expanded(child: Text(c.discoveredNote)),
                    ]),
                  ),
                ],
                if (c.bio.isNotEmpty) ...<Widget>[
                  const SizedBox(height: NafarSpacing.md),
                  Text(c.bio),
                ],
                const SizedBox(height: NafarSpacing.md),
                if (c.isMe)
                  OutlinedButton.icon(
                    key: const Key('creator-edit'),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(l10n.creatorEditBio),
                    onPressed: () => _editBio(context, ref, c),
                  )
                else
                  SizedBox(
                    width: double.infinity,
                    child: c.following
                        ? OutlinedButton(
                            key: const Key('creator-unfollow'),
                            onPressed: () async {
                              await ref.read(watchRepositoryProvider).follow(userId, on: false);
                              ref.invalidate(creatorProvider(userId));
                            },
                            child: Text(l10n.watchFollowing),
                          )
                        : FilledButton(
                            key: const Key('creator-follow'),
                            onPressed: () async {
                              await ref.read(watchRepositoryProvider).follow(userId, on: true);
                              ref.invalidate(creatorProvider(userId));
                            },
                            child: Text(l10n.watchFollow),
                          ),
                  ),
                if (theirs.isNotEmpty) ...<Widget>[
                  const SizedBox(height: NafarSpacing.section),
                  Text(l10n.creatorRecitals, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: NafarSpacing.sm),
                  for (final r in theirs) RecitalCard(recital: r, onDark: false),
                ],
                const SizedBox(height: NafarSpacing.section),
                Text(l10n.creatorVideos, style: Theme.of(context).textTheme.titleMedium),
              ]),
            ),
          ),
          if (clips.clips.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
                child: clips.loading ? const LinearProgressIndicator() : Text(l10n.creatorNoVideos),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  childAspectRatio: 9 / 14,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                ),
                itemCount: clips.clips.length,
                itemBuilder: (_, i) => _ClipThumb(
                  clip: clips.clips[i],
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => _CreatorPlayer(userId: userId, initial: i),
                  )),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: NafarSpacing.xxl)),
        ]),
      ),
    );
  }
}

class _ClipThumb extends StatelessWidget {
  const _ClipThumb({required this.clip, required this.onTap});

  final WatchClip clip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final poster = clip.posterUrl;
    return InkWell(
      key: Key('creator-clip-${clip.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(NafarRadius.sm),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(NafarRadius.sm),
        child: Stack(fit: StackFit.expand, children: <Widget>[
          if (poster != null)
            Image.network(poster, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const _ThumbFallback())
          else
            const _ThumbFallback(),
          if (clip.audioOnly) const Center(child: Icon(Icons.graphic_eq, color: NafarBrand.goldLight, size: 30)),
          PositionedDirectional(
            start: 6,
            end: 6,
            bottom: 6,
            child: Text(clip.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: NafarBrand.ivory, fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    );
  }
}

class _ThumbFallback extends StatelessWidget {
  const _ThumbFallback();

  @override
  Widget build(BuildContext context) => const DecoratedBox(decoration: BoxDecoration(gradient: recitalGradient));
}

/// The creator's videos, full screen, swiped like the feed.
class _CreatorPlayer extends ConsumerStatefulWidget {
  const _CreatorPlayer({required this.userId, required this.initial});

  final String userId;
  final int initial;

  @override
  ConsumerState<_CreatorPlayer> createState() => _CreatorPlayerState();
}

class _CreatorPlayerState extends ConsumerState<_CreatorPlayer> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _current = widget.initial;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = creatorFeedProvider(widget.userId);
    final s = ref.watch(source);
    return Scaffold(
      backgroundColor: NafarColors.stage,
      extendBodyBehindAppBar: true,
      appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: NafarBrand.ivory),
      body: PageView.builder(
        controller: _pages,
        scrollDirection: Axis.vertical,
        itemCount: s.clips.length,
        onPageChanged: (i) => setState(() => _current = i),
        itemBuilder: (_, i) => ClipPage(clip: s.clips[i], active: i == _current, source: source),
      ),
    );
  }
}
