import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../auth/data/auth_repository.dart';
import '../../settings/presentation/block.dart';
import '../../home/presentation/home_shell.dart' show filmThenPost;
import '../application/watch_controllers.dart';
import '../data/watch_repository.dart';
import 'explore_screen.dart';
import 'live_hub_screen.dart';
import 'share_invite.dart';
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
    void reload() {
      ref.invalidate(creatorProvider(userId));
      ref.invalidate(creatorFeedProvider(userId));
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(creator.valueOrNull?.displayName ?? ''),
        actions: <Widget>[
          IconButton(onPressed: reload, icon: const Icon(Icons.refresh), tooltip: l10n.retry),
          if (creator.valueOrNull != null)
            IconButton(
              key: const Key('creator-share'),
              tooltip: l10n.shareAction,
              icon: const Icon(Icons.ios_share),
              onPressed: () => shareCreator(context, creator.requireValue),
            ),
          if (creator.valueOrNull case final c? when !c.isMe && !c.blocked)
            PopupMenuButton<String>(
              key: const Key('creator-menu'),
              tooltip: l10n.moreActions,
              onSelected: (_) async {
                if (await confirmBlock(context, ref, userId, c.displayName)) reload();
              },
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                PopupMenuItem<String>(
                    key: const Key('creator-block'), value: 'block', child: Text(l10n.blockAction)),
              ],
            ),
        ],
      ),
      body: creator.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          WatchErrorText(e), TextButton(onPressed: reload, child: Text(l10n.retry)),
        ])),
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
                if (c.isMe) ...<Widget>[
                  FilledButton.icon(
                    key: const Key('creator-film'),
                    icon: const Icon(Icons.videocam_outlined),
                    label: Text(l10n.filmTitle),
                    onPressed: () => filmThenPost(context),
                  ),
                  const SizedBox(height: NafarSpacing.sm),
                  OutlinedButton.icon(
                    key: const Key('creator-edit'),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(l10n.creatorEditBio),
                    onPressed: () => _editBio(context, ref, c),
                  ),
                ] else if (c.blocked) ...<Widget>[
                  Text(l10n.blockedState, style: const TextStyle(color: NafarColors.textMuted)),
                  const SizedBox(height: NafarSpacing.sm),
                  OutlinedButton(
                    key: const Key('creator-unblock'),
                    onPressed: () async {
                      try {
                        await ref.read(authRepositoryProvider).block(userId, on: false);
                        reload();
                      } on Object catch (e) {
                        if (context.mounted) showErrorSnack(context, e);
                      }
                    },
                    child: Text(l10n.blockUndo),
                  ),
                ] else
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
                child: clips.loading
                    ? const LinearProgressIndicator()
                    : clips.error != null
                        ? Column(children: <Widget>[
                            WatchErrorText(clips.error!),
                            TextButton(onPressed: reload, child: Text(l10n.retry)),
                          ])
                        : Text(l10n.creatorNoVideos),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  childAspectRatio: 9 / 14,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                ),
                itemCount: clips.clips.length,
                itemBuilder: (_, i) => ClipThumb(
                  clip: clips.clips[i],
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ClipsPlayer(source: creatorFeedProvider(userId), initial: i),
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
