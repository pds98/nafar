import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import '../data/watch_repository.dart';
import 'explore_screen.dart';
import 'live_hub_screen.dart';
import 'watch_widgets.dart';

/// What the search box found for [query] (cached while the screen is open).
final searchProvider = FutureProvider.autoDispose.family<SearchResult, String>(
    (ref, q) => ref.watch(watchRepositoryProvider).search(q));

/// The videos found, played one after the other like the feed.
final searchFeedProvider = StateNotifierProvider.autoDispose.family<FeedController, FeedState, String>((ref, q) {
  final repo = ref.watch(watchRepositoryProvider);
  return FeedController(repo, source: () async => (await repo.search(q)).clips);
});

/// Search from the home screen: "comment prier" gives the videos about prayer, "Al Badri" gives
/// his page and his videos. One box for talents, videos and recitals.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initial = ''});

  final String initial;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final _field = TextEditingController(text: widget.initial);
  late String _query = widget.initial.trim();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _changed(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = text.trim());
    });
  }

  void _set(String text) {
    _debounce?.cancel();
    _field.text = text;
    _field.selection = TextSelection.collapsed(offset: text.length);
    setState(() => _query = text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const Key('search-field'),
          controller: _field,
          autofocus: widget.initial.isEmpty,
          textInputAction: TextInputAction.search,
          onChanged: _changed,
          onSubmitted: _set,
          decoration: InputDecoration(
            hintText: l10n.searchHint,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            suffixIcon: _field.text.isEmpty
                ? null
                : IconButton(
                    key: const Key('search-clear'),
                    tooltip: l10n.searchClear,
                    icon: const Icon(Icons.close),
                    onPressed: () => _set(''),
                  ),
          ),
        ),
      ),
      body: _query.isEmpty ? _Ideas(onPick: _set) : _Results(query: _query),
    );
  }
}

class _Ideas extends StatelessWidget {
  const _Ideas({required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ideas = <String>[l10n.searchIdeaPray, l10n.searchIdeaAblutions, 'Al-Mulk', 'Ya-Sin', 'Al-Fatiha'];
    return ListView(padding: const EdgeInsets.all(NafarSpacing.gutter), children: <Widget>[
      Text(l10n.searchIntro, style: const TextStyle(color: NafarColors.textMuted, height: 1.45)),
      const SizedBox(height: NafarSpacing.lg),
      Text(l10n.searchIdeas, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: NafarSpacing.sm),
      Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
        for (final (i, idea) in ideas.indexed)
          ActionChip(
            key: Key('search-idea-$i'),
            avatar: const Icon(Icons.search, size: 18),
            label: Text(idea),
            onPressed: () => onPick(idea),
          ),
      ]),
    ]);
  }
}

class _Results extends ConsumerWidget {
  const _Results({required this.query});

  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(searchProvider(query));
    final text = Theme.of(context).textTheme;
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: WatchErrorText(e)),
      data: (r) {
        if (r.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(NafarSpacing.xl),
            child: Text(l10n.searchNothing(query),
                key: const Key('search-nothing'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: NafarColors.textMuted, height: 1.45)),
          );
        }
        return CustomScrollView(slivers: <Widget>[
          if (r.creators.isNotEmpty) ...<Widget>[
            _heading(context, l10n.searchTalents),
            SliverList.builder(
              itemCount: r.creators.length,
              itemBuilder: (_, i) => _CreatorTile(r.creators[i]),
            ),
          ],
          if (r.recitals.isNotEmpty) ...<Widget>[
            _heading(context, l10n.searchLives),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
              sliver: SliverList.builder(
                itemCount: r.recitals.length,
                itemBuilder: (_, i) => RecitalCard(recital: r.recitals[i], onDark: false),
              ),
            ),
          ],
          if (r.clips.isNotEmpty) ...<Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    NafarSpacing.gutter, NafarSpacing.xl, NafarSpacing.gutter, NafarSpacing.sm),
                child: Text('${l10n.searchVideos} · ${r.clips.length}', style: text.titleMedium),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  childAspectRatio: 9 / 14,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                ),
                itemCount: r.clips.length,
                itemBuilder: (_, i) => ClipThumb(
                  clip: r.clips[i],
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ClipsPlayer(source: searchFeedProvider(query), initial: i),
                  )),
                ),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: NafarSpacing.xxl)),
        ]);
      },
    );
  }

  Widget _heading(BuildContext context, String title) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xl, NafarSpacing.gutter, NafarSpacing.sm),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
      );
}

class _CreatorTile extends StatelessWidget {
  const _CreatorTile(this.c);

  final Creator c;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListTile(
      key: Key('search-creator-${c.userId}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
      leading: InitialsAvatar(c.displayName, size: 48),
      title: Row(children: <Widget>[
        Flexible(child: Text(c.displayName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
        if (c.verified) ...<Widget>[
          const SizedBox(width: 4),
          const Icon(Icons.verified, size: 16, color: NafarBrand.gold),
        ],
      ]),
      subtitle: Text(<String>[if (c.region.isNotEmpty) c.region, l10n.creatorStats(c.followers, c.clips)].join(' · ')),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(Routes.watchCreator(c.userId)),
    );
  }
}
