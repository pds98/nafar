import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../home/presentation/home_shell.dart' show filmThenPost;
import '../application/watch_controllers.dart';
import '../data/watch_repository.dart';
import 'explore_screen.dart' show ClipThumb;
import 'watch_widgets.dart';

/// Talents, open to everyone: each person with the videos they filmed and put here. The latest
/// video first, never by popularity. Auditions for the competitions stay one tap away.
class TalentStageScreen extends ConsumerStatefulWidget {
  const TalentStageScreen({super.key});

  @override
  ConsumerState<TalentStageScreen> createState() => _TalentStageScreenState();
}

class _TalentStageScreenState extends ConsumerState<TalentStageScreen> {
  static const _page = 30; // people per page (TALENTS_PAGE on the server)

  final _older = <TalentEntry>[];
  bool _loadingMore = false;
  bool _end = false;

  Future<void> _refresh() async {
    setState(() {
      _older.clear();
      _end = false;
    });
    ref.invalidate(talentsPageProvider);
    try {
      await ref.read(talentsPageProvider.future);
    } on Object {
      // shown in the page
    }
  }

  Future<void> _more(DateTime before) async {
    setState(() => _loadingMore = true);
    try {
      final next = await ref.read(watchRepositoryProvider).talents(before: before);
      if (!mounted) return;
      setState(() {
        _older.addAll(next);
        _end = next.length < _page;
      });
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(watchError(context, e))));
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final first = ref.watch(talentsPageProvider);
    return Scaffold(
      backgroundColor: NafarColors.stage,
      appBar: AppBar(
        backgroundColor: NafarColors.stage,
        foregroundColor: NafarBrand.ivory,
        title: Text(l10n.talentStageTitle),
        actions: <Widget>[
          TextButton.icon(
            key: const Key('talent-auditions'),
            style: TextButton.styleFrom(foregroundColor: NafarBrand.goldLight),
            icon: const Icon(Icons.mic_none_outlined),
            label: Text(l10n.talentStageAuditions),
            onPressed: () async {
              final path = await showModalBottomSheet<String>(
                context: context,
                showDragHandle: true,
                builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                  ListTile(
                    key: const Key('talent-new-contest'),
                    leading: const Icon(Icons.emoji_events_outlined),
                    title: Text(l10n.contestCreate),
                    subtitle: Text(l10n.contestCreateHint),
                    onTap: () => Navigator.pop(sheet, Routes.watchNewContest),
                  ),
                  ListTile(
                    leading: const Icon(Icons.live_tv),
                    title: Text(l10n.contestJoinLive),
                    subtitle: Text(l10n.contestJoinLiveHint),
                    onTap: () => Navigator.pop(sheet, Routes.live),
                  ),
                  ListTile(
                    leading: const Icon(Icons.mic_none),
                    title: Text(l10n.contestAuditions),
                    subtitle: Text(l10n.contestAuditionsHint),
                    onTap: () => Navigator.pop(sheet, Routes.talents),
                  ),
                ])),
              );
              if (!context.mounted || path == null) return;
              path == Routes.live ? context.go(path) : unawaited(context.push(path));
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: first.when(
          loading: () => const Center(child: CircularProgressIndicator(color: NafarBrand.gold)),
          error: (e, _) => ListView(
            padding: const EdgeInsets.all(NafarSpacing.gutter),
            children: <Widget>[WatchErrorText(e, onDark: true)],
          ),
          data: (page) {
            final people = <TalentEntry>[...page, ..._older];
            final last = people.isEmpty ? null : people.last.latestAt;
            final more = !_end && page.length >= _page && last != null;
            return ListView(
              padding: const EdgeInsets.only(bottom: NafarSpacing.xxl),
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.md),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                    Text(l10n.talentStageIntro, style: const TextStyle(color: NafarColors.onStageMuted, height: 1.4)),
                    const SizedBox(height: NafarSpacing.md),
                    FilledButton.icon(
                      key: const Key('talent-film'),
                      style:
                          FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
                      icon: const Icon(Icons.videocam_outlined),
                      label: Text(l10n.talentStageFilm),
                      onPressed: () => filmThenPost(context),
                    ),
                  ]),
                ),
                if (people.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(NafarSpacing.gutter),
                    child: Text(l10n.talentStageEmpty,
                        key: const Key('talent-empty'), style: const TextStyle(color: NafarColors.onStageMuted)),
                  ),
                for (final t in people) _TalentRow(entry: t),
                if (more)
                  Center(
                    child: TextButton(
                      key: const Key('talent-more'),
                      style: TextButton.styleFrom(foregroundColor: NafarBrand.goldLight),
                      onPressed: _loadingMore ? null : () => _more(last),
                      child: Text(l10n.talentStageMore),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TalentRow extends StatelessWidget {
  const _TalentRow({required this.entry});

  final TalentEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = entry.creator;
    return Padding(
      padding: const EdgeInsets.only(top: NafarSpacing.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        InkWell(
          key: Key('talent-${c.userId}'),
          onTap: () => context.push(Routes.watchCreator(c.userId)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter, vertical: NafarSpacing.xs),
            child: Row(children: <Widget>[
              InitialsAvatar(c.displayName, size: 48),
              const SizedBox(width: NafarSpacing.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Row(children: <Widget>[
                    Flexible(
                      child: Text(c.displayName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: NafarBrand.ivory, fontSize: 16, fontWeight: FontWeight.w800)),
                    ),
                    if (c.verified) ...<Widget>[
                      const SizedBox(width: NafarSpacing.xs),
                      Tooltip(
                        message: context.l10n.watchVerified,
                        child: const Icon(Icons.verified, size: 16, color: NafarBrand.gold),
                      ),
                    ],
                  ]),
                  if (c.region.isNotEmpty)
                    Text(c.region, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 13)),
                ]),
              ),
              const Icon(Icons.chevron_right, color: NafarBrand.ivory),
            ]),
          ),
        ),
        const SizedBox(height: NafarSpacing.sm),
        SizedBox(
          height: 210,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
            itemCount: entry.clips.length,
            separatorBuilder: (_, __) => const SizedBox(width: NafarSpacing.sm),
            itemBuilder: (_, i) => SizedBox(
              width: 135,
              child: ClipThumb(
                clip: entry.clips[i],
                onTap: () => context.push(Routes.watchCreator(c.userId)),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
