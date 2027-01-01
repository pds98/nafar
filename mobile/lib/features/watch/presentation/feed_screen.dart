import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';


import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../quran_progress/application/progress_controller.dart';
import '../../offline/presentation/downloads_screen.dart' show ClipDownloadButton;
import '../application/watch_controllers.dart';
import '../../notifications/data/notifications_repository.dart';
import '../data/watch_repository.dart';
import '../../auth/data/auth_repository.dart';
import '../../connect/presentation/connect_widgets.dart' show pickReportReason;
import '../../settings/presentation/block.dart';
import 'quick_profile.dart';
import '../../home/presentation/home_shell.dart' show showCreateSheet;
import 'share_invite.dart';
import 'verse_panel.dart';
import 'watch_widgets.dart';

/// Builds the player of one clip. Overridden in tests (no platform player there).
final clipPlayerFactoryProvider = Provider<VideoPlayerController? Function(String url)>(
    (ref) => (url) => VideoPlayerController.networkUrl(Uri.parse(url)));

/// Browsers block sound until the person touches the page: the feed starts
/// muted, the first touch turns the sound on for every clip after it.
final feedSoundOnProvider = StateProvider<bool>((ref) => false);

/// Home: recitations that flow one after the other, newest first.
class FeedScreen extends ConsumerStatefulWidget {
  const FeedScreen({super.key});

  @override
  ConsumerState<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends ConsumerState<FeedScreen> {
  final _pages = PageController();
  int _current = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(feedControllerProvider);
    final ctrl = ref.read(feedControllerProvider.notifier);
    final onAir = ref.watch(openRecitalsProvider).valueOrNull?.where((r) => r.onAir).toList() ?? const <Recital>[];
    final live = onAir.length;
    return Scaffold(
      backgroundColor: NafarColors.stage,
      body: Stack(children: <Widget>[
        Positioned.fill(
          child: s.clips.isEmpty
              ? _Empty(loading: s.loading, following: s.following, error: s.error)
              : PageView.builder(
                  key: const Key('feed-pages'),
                  controller: _pages,
                  scrollDirection: Axis.vertical,
                  itemCount: s.clips.length,
                  onPageChanged: (i) {
                    setState(() => _current = i);
                    if (i >= s.clips.length - 3) unawaited(ctrl.loadMore());
                  },
                  itemBuilder: (_, i) => ClipPage(clip: s.clips[i], active: i == _current),
                ),
        ),
        // Top: tabs and the live badge
        PositionedDirectional(
          top: 0,
          start: 0,
          end: 0,
          child: SafeArea(
            bottom: false,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.sm, 0),
              child: Row(children: <Widget>[
                // On a narrow phone the two tabs shrink a little rather than push the icons out.
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                      _Tab(l10n.feedForYou, selected: !s.following, onTap: () => ctrl.load(following: false)),
                      const SizedBox(width: NafarSpacing.lg),
                      _Tab(l10n.feedFollowing, selected: s.following, onTap: () => ctrl.load(following: true)),
                    ]),
                  ),
                ),
                const SizedBox(width: NafarSpacing.sm),
                _TopIcon(
                  key: const Key('feed-search'),
                  icon: Icons.search,
                  tooltip: l10n.searchTitle,
                  onTap: () => context.push(Routes.watchSearch),
                ),
                _TopIcon(
                  key: const Key('feed-filter'),
                  icon: Icons.tune,
                  tooltip: l10n.feedFilters,
                  dot: s.filter.active,
                  onTap: () => showFeedFilters(context, s.filter, (f) => ctrl.load(filter: f)),
                ),
                _TopIcon(
                  key: const Key('feed-explore'),
                  icon: Icons.explore_outlined,
                  tooltip: l10n.exploreTitle,
                  onTap: () => context.push(Routes.watchExplore),
                ),
                Consumer(builder: (context, ref, _) {
                  final unread = ref.watch(notificationsProvider).valueOrNull?.unread ?? 0;
                  return _TopIcon(
                    key: const Key('notification-bell'),
                    icon: unread > 0 ? Icons.notifications : Icons.notifications_none,
                    tooltip: l10n.notificationsTitle,
                    dot: unread > 0,
                    onTap: () => context.push(Routes.notifications),
                  );
                }),
                _TopIcon(
                  key: const Key('feed-create'),
                  icon: Icons.add_circle,
                  tooltip: l10n.navCreate,
                  onTap: () => showCreateSheet(context),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xs, NafarSpacing.gutter, 0),
              child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
                const _DailyReading(),
                _TalentsPill(
                  key: const Key('feed-talents'),
                  onTap: () => context.push(Routes.watchTalents),
                ),
              ]),
            ),
            if (live > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, 0),
                child: _LiveBanner(
                  key: const Key('feed-live-badge'),
                  recital: onAir.first,
                  others: live - 1,
                  onTap: () => live == 1 ? context.push(Routes.watchRecital(onAir.first.id)) : context.go(Routes.live),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Keep updates to today's reading isolated from the video player.
class _DailyReading extends ConsumerWidget {
  const _DailyReading();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final progress = ref.watch(progressProvider);
    final tracker = ref.read(progressProvider.notifier);
    final today = tracker.pagesToday;
    final goal = progress.dailyGoal;
    final page = progress.lastPage;
    final due = tracker.dueToday.length;
    final caption = goal > 0 ? l.progressGoalDone(today, goal) : l.progressPagesToday(today);
    return Material(
      color: const Color(0xED073B32),
      shape: const StadiumBorder(side: BorderSide(color: Color(0x80C9A45C))),
      child: InkWell(
        key: const Key('daily-reading'),
        customBorder: const StadiumBorder(),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          builder: (sheet) {
            void open(String path) {
              Navigator.of(sheet).pop();
              context.push(path);
            }
            return SafeArea(child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: <Widget>[
                Text(l.progressTitle, style: Theme.of(sheet).textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(caption),
                if (goal > 0) ...<Widget>[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: (today / goal).clamp(0.0, 1.0).toDouble()),
                ],
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () => open(page == null ? Routes.quranBook : Routes.quranBookAt(page)),
                  icon: const Icon(Icons.menu_book_outlined),
                  label: Text(page == null ? l.mushafOpen : '${l.progressResume} · ${l.progressPagesShort(page)}'),
                ),
                ListTile(
                  leading: const Icon(Icons.history_edu),
                  title: Text(l.progressReviewToday),
                  subtitle: Text(due == 0 ? l.progressNoReview : l.progressLearningCount(due)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(Routes.quranProgress),
                ),
                ListTile(
                  leading: const Icon(Icons.flag_outlined),
                  title: Text(l.progressGoal),
                  subtitle: Text(l.progressStreak(tracker.streak)),
                  onTap: () => open(Routes.quranProgress),
                ),
              ],
            ));
          },
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Badge(isLabelVisible: due > 0, child: const Icon(Icons.menu_book_outlined, color: NafarBrand.gold, size: 18)),
            const SizedBox(width: 8),
            Flexible(child: Text(page == null ? l.bookTitle : '${l.progressResume} · $page',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: NafarBrand.ivory))),
          ]),
        ),
      ),
    );
  }
}

class _TopIcon extends StatelessWidget {
  const _TopIcon({super.key, required this.icon, required this.tooltip, required this.onTap, this.dot = false});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool dot;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        visualDensity: VisualDensity.compact,
        icon: Badge(
          isLabelVisible: dot,
          backgroundColor: NafarBrand.gold,
          smallSize: 8,
          child: Icon(icon, color: NafarBrand.ivory, shadows: const <Shadow>[Shadow(blurRadius: 8)]),
        ),
      );
}

/// The way to the Talents page: people and the videos they filmed.
class _TalentsPill extends StatelessWidget {
  const _TalentsPill({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xB3081A24),
        shape: const StadiumBorder(side: BorderSide(color: Color(0x80C9A45C))),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              const Icon(Icons.star, color: NafarBrand.gold, size: 16),
              const SizedBox(width: 6),
              Text(context.l10n.talentStageTitle,
                  style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700, fontSize: 13)),
            ]),
          ),
        ),
      );
}

/// "Live now" banner: the first recital on air, by name, and how many others.
class _LiveBanner extends StatelessWidget {
  const _LiveBanner({super.key, required this.recital, required this.others, required this.onTap});

  final Recital recital;
  final int others;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Material(
      color: const Color(0xB3081A24),
      shape: const StadiumBorder(side: BorderSide(color: Color(0x66E0574A))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            const LiveBadge(),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                others > 0
                    ? l10n.feedLiveBannerMore(recital.hostName, others)
                    : l10n.feedLiveBanner(recital.hostName),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, color: NafarBrand.ivory, size: 18),
          ]),
        ),
      ),
    );
  }
}

/// Filters: reading (Hafs or Warsh), a surah, young talents.
Future<void> showFeedFilters(BuildContext context, FeedFilter current, ValueChanged<FeedFilter> apply) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _FiltersSheet(current: current, apply: apply),
    );

class _FiltersSheet extends ConsumerStatefulWidget {
  const _FiltersSheet({required this.current, required this.apply});

  final FeedFilter current;
  final ValueChanged<FeedFilter> apply;

  @override
  ConsumerState<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends ConsumerState<_FiltersSheet> {
  late String? _riwaya = widget.current.riwaya;
  late int? _surah = widget.current.surah;
  late bool _young = widget.current.young;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surahs = ref.watch(surahListProvider(_riwaya ?? 'hafs')).valueOrNull;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(l10n.feedFilters, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: NafarSpacing.md),
          SegmentedButton<String>(
            key: const Key('filter-riwaya'),
            segments: <ButtonSegment<String>>[
              ButtonSegment<String>(value: '', label: Text(l10n.filterAll)),
              const ButtonSegment<String>(value: 'hafs', label: Text('Hafs')),
              const ButtonSegment<String>(value: 'warsh', label: Text('Warsh')),
            ],
            selected: <String>{_riwaya ?? ''},
            onSelectionChanged: (v) => setState(() {
              _riwaya = v.first.isEmpty ? null : v.first;
              _surah = null;
            }),
          ),
          const SizedBox(height: NafarSpacing.md),
          DropdownButtonFormField<int?>(
            key: const Key('filter-surah'),
            isExpanded: true,
            value: _surah,
            decoration: InputDecoration(labelText: l10n.postSurah),
            items: <DropdownMenuItem<int?>>[
              DropdownMenuItem<int?>(value: null, child: Text(l10n.filterAllSurahs)),
              for (final su in surahs ?? const <Surah>[])
                DropdownMenuItem<int?>(value: su.number, child: Text('${su.number}. ${su.nameTranslit} · ${su.nameAr}')),
            ],
            onChanged: (v) => setState(() => _surah = v),
          ),
          SwitchListTile(
            key: const Key('filter-young'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.filterYoung),
            subtitle: Text(l10n.filterYoungHint),
            value: _young,
            onChanged: (v) => setState(() => _young = v),
          ),
          const SizedBox(height: NafarSpacing.sm),
          Row(children: <Widget>[
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                widget.apply(const FeedFilter());
              },
              child: Text(l10n.filterReset),
            ),
            const Spacer(),
            FilledButton(
              key: const Key('filter-apply'),
              onPressed: () {
                Navigator.pop(context);
                widget.apply(FeedFilter(riwaya: _riwaya, surah: _surah, young: _young));
              },
              child: Text(l10n.filterApply),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab(this.label, {required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: NafarTouch.minTarget),
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: selected ? NafarBrand.gold : Colors.transparent, width: 2))),
            child: Text(label,
                style: TextStyle(
                    color: selected ? NafarBrand.ivory : const Color(0xB3EEF2EC),
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    shadows: const <Shadow>[Shadow(blurRadius: 8, color: Color(0x80000000))])),
          ),
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.loading, required this.following, this.error});

  final bool loading;
  final bool following;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (loading) return const Center(child: CircularProgressIndicator(color: NafarBrand.gold));
    return Container(
      decoration: const BoxDecoration(gradient: recitalGradient),
      padding: const EdgeInsets.all(NafarSpacing.xxl),
      alignment: Alignment.center,
      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        const Icon(Icons.graphic_eq, size: 48, color: NafarBrand.gold),
        const SizedBox(height: NafarSpacing.lg),
        Text(following ? l10n.feedEmptyFollowing : l10n.feedEmpty,
            textAlign: TextAlign.center, style: const TextStyle(color: NafarBrand.ivory, fontSize: 16, height: 1.5)),
        if (error != null) WatchErrorText(error!, onDark: true),
        const SizedBox(height: NafarSpacing.xl),
        FilledButton.icon(
          key: const Key('feed-empty-post'),
          style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
          icon: const Icon(Icons.add),
          label: Text(l10n.createVideo),
          onPressed: () => context.push(Routes.watchPost),
        ),
      ]),
    );
  }
}

/// One recitation, full screen.
class ClipPage extends ConsumerStatefulWidget {
  const ClipPage({super.key, required this.clip, required this.active, this.source});

  final WatchClip clip;
  final bool active;

  /// Where likes, saves and views are kept (the main feed by default).
  final AutoDisposeStateNotifierProvider<FeedController, FeedState>? source;

  @override
  ConsumerState<ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends ConsumerState<ClipPage> with WidgetsBindingObserver {
  VideoPlayerController? _player;
  Timer? _viewTimer;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  bool _visible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.of(context) && (ModalRoute.isCurrentOf(context) ?? true);
    if (_visible == visible) return;
    _visible = visible;
    if (!visible) {
      _release();
    } else if (widget.active && !_paused) {
      unawaited(_start());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _release();
    } else if (state == AppLifecycleState.resumed && mounted && widget.active && _player == null && !_paused) {
      unawaited(_start());
    }
  }

  @override
  void didUpdateWidget(ClipPage old) {
    super.didUpdateWidget(old);
    if (widget.active && (!old.active || old.clip.id != widget.clip.id)) {
      _release();
      _paused = false;
      unawaited(_start());
    }
    if (!widget.active && old.active) _release();
  }

  Future<void> _start() async {
    if (!_visible || _player != null) return;
    final url = widget.clip.videoUrl;
    if (url == null) return;
    final p = ref.read(clipPlayerFactoryProvider)(url);
    if (p == null) return;
    _player = p;
    try {
      await p.initialize();
      if (!mounted || _player != p) return;
      await p.setLooping(true);
      if (!mounted || _player != p) return;
      await p.setVolume(ref.read(feedSoundOnProvider) ? 1 : 0);
      if (!mounted || _player != p) return;
      await p.play();
      if (!mounted || _player != p) return;
      setState(() => _paused = false);
      _viewTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) unawaited(ref.read((widget.source ?? feedControllerProvider).notifier).viewed(widget.clip));
      });
    } on Object {
      if (mounted) setState(() {});
    }
  }

  void _release() {
    _viewTimer?.cancel();
    final p = _player;
    _player = null;
    unawaited(p?.dispose());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _release();
    super.dispose();
  }

  Future<void> _tap() async {
    final p = _player;
    if (p == null && widget.active && _paused) {
      await _start();
      return;
    }
    if (!ref.read(feedSoundOnProvider)) {
      ref.read(feedSoundOnProvider.notifier).state = true;
      await p?.setVolume(1);
      if (p != null && !p.value.isPlaying) await p.play();
      setState(() => _paused = false);
      return;
    }
    if (p == null && widget.active) {
      await _start();
      return;
    }
    if (p == null || !p.value.isInitialized) return;
    if (p.value.isPlaying) {
      await p.pause();
      setState(() => _paused = true);
    } else {
      await p.play();
      setState(() => _paused = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = widget.clip;
    final ctrl = ref.read((widget.source ?? feedControllerProvider).notifier);
    final soundOn = ref.watch(feedSoundOnProvider);
    final me = ref.watch(myIdProvider).valueOrNull;
    final p = _player;
    final ready = p != null && p.value.isInitialized && !c.audioOnly;
    return GestureDetector(
      onTap: _tap,
      child: Stack(fit: StackFit.expand, children: <Widget>[
        // Picture: the video, else its poster, else (sound only) the night green
        if (ready)
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(width: p.value.size.width, height: p.value.size.height, child: VideoPlayer(p)),
          )
        else if (c.posterUrl != null && !c.audioOnly)
          Image.network(c.posterUrl!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox())
        else
          DecoratedBox(
            decoration: const BoxDecoration(gradient: recitalGradient),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                const Icon(Icons.graphic_eq, size: 72, color: NafarBrand.gold),
                if (c.featuresMinor)
                  Padding(
                    padding: const EdgeInsets.all(NafarSpacing.xl),
                    child: Text(l10n.watchSoundOnly,
                        textAlign: TextAlign.center, style: const TextStyle(color: NafarColors.onStageMuted)),
                  ),
              ]),
            ),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: <double>[0, 0.22, 0.55, 1],
              colors: <Color>[Color(0x8C050F15), Color(0x00050F15), Color(0x00050F15), Color(0xEB050F15)],
            ),
          ),
        ),
        if (!soundOn && widget.active)
          Center(
            child: Container(
              key: const Key('feed-sound-hint'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: const Color(0x99081A24), borderRadius: BorderRadius.circular(999)),
              child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                const Icon(Icons.volume_up_outlined, color: NafarBrand.ivory, size: 18),
                const SizedBox(width: 8),
                Text(l10n.feedTapForSound,
                    style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700)),
              ]),
            ),
          )
        else if (_paused)
          const Center(child: Icon(Icons.play_arrow_rounded, size: 84, color: Color(0xCCFAF8F1))),
        // Right: actions
        Positioned(
          right: 10,
          bottom: 150,
          child: Column(children: <Widget>[
            InkWell(
              onTap: () => context.push(Routes.watchCreator(c.authorId)),
              child: InitialsAvatar(c.authorName, size: 46),
            ),
            const SizedBox(height: NafarSpacing.lg),
            _Action(
                key: const Key('clip-like'),
                icon: c.likedByMe ? Icons.favorite : Icons.favorite_border,
                color: c.likedByMe ? NafarStatusColors.live : NafarBrand.ivory,
                label: _compact(c.likes),
                tooltip: l10n.watchLike,
                onTap: () => ctrl.toggleLike(c)),
            _Action(
                key: const Key('clip-comments'),
                icon: Icons.chat_bubble_outline,
                label: _compact(c.comments),
                tooltip: l10n.watchComments,
                onTap: () => showCommentsSheet(context, c, onCount: (n) => ctrl.commented(c.id, n))),
            _Action(
                key: const Key('clip-save'),
                icon: c.savedByMe ? Icons.bookmark : Icons.bookmark_border,
                label: l10n.watchSave,
                tooltip: l10n.watchSave,
                onTap: () => ctrl.toggleSave(c)),
            _Action(
                key: const Key('clip-share'),
                icon: Icons.reply,
                flip: true,
                label: l10n.watchShare,
                tooltip: l10n.watchShare,
                onTap: () => shareClip(context, c)),
            ClipDownloadButton(clip: c, color: NafarBrand.ivory),
          ]),
        ),
        // Bottom: who, what, which reading
        Positioned(
          left: NafarSpacing.gutter,
          right: 86,
          bottom: 28,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            VerseStrip(clip: c),
            Row(children: <Widget>[
              Flexible(
                child: InkWell(
                  onTap: () => context.push(Routes.watchCreator(c.authorId)),
                  child: Text(c.authorName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: NafarBrand.ivory, fontSize: 16, fontWeight: FontWeight.w800)),
                ),
              ),
              if (c.authorVerified) ...<Widget>[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration:
                      BoxDecoration(color: NafarBrand.gold, borderRadius: BorderRadius.circular(NafarRadius.chip)),
                  child: Text(l10n.watchVerified,
                      style: const TextStyle(color: NafarBrand.navy, fontSize: 11, fontWeight: FontWeight.w800)),
                ),
              ],
              const SizedBox(width: 10),
              OutlinedButton(
                key: const Key('clip-follow'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: NafarBrand.ivory,
                  side: const BorderSide(color: NafarBrand.ivory, width: 1.5),
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: const StadiumBorder(),
                ),
                onPressed: () => ctrl.follow(c),
                child: Text(c.followingAuthor ? l10n.watchFollowing : l10n.watchFollow,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
              ),
              if (me != null && me != c.authorId)
                PopupMenuButton<String>(
                  key: const Key('clip-more'),
                  tooltip: l10n.moreActions,
                  icon: const Icon(Icons.more_horiz, color: NafarBrand.ivory),
                  onSelected: (v) async {
                    if (v == 'report') {
                      await reportClip(context, ref, c.id);
                    } else if (await confirmBlock(context, ref, c.authorId, c.authorName)) {
                      await ctrl.load();
                    }
                  },
                  itemBuilder: (_) => <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(value: 'report', child: Text(l10n.connectReport)),
                    PopupMenuItem<String>(value: 'block', child: Text(l10n.blockAction)),
                  ],
                ),
            ]),
            const SizedBox(height: 8),
            Text(c.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontFamily: NafarTypography.displayFamily,
                    color: NafarBrand.ivory,
                    fontSize: 24,
                    height: 1.1,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
              if (c.isReplay) GlassChip(l10n.replayBadge, icon: Icons.replay),
              if (c.isHighlight) GlassChip(l10n.highlightBadge, icon: Icons.bookmark),
              GlassChip(riwayaLabel(c.riwaya)),
              if (c.reference != null) GlassChip(c.reference!),
              if (c.region.isNotEmpty) GlassChip(c.region, icon: Icons.place_outlined),
              GlassChip(l10n.watchViews(c.views)),
            ]),
            if (ready) ...<Widget>[
              const SizedBox(height: 10),
              VideoProgressIndicator(p,
                  allowScrubbing: true,
                  padding: EdgeInsets.zero,
                  colors: const VideoProgressColors(
                      playedColor: NafarBrand.gold,
                      bufferedColor: Color(0x55FAF8F1),
                      backgroundColor: Color(0x33FAF8F1))),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Reports a video to the moderators. Their author never learns who did.
Future<void> reportClip(BuildContext context, WidgetRef ref, String id) async {
  final repo = ref.read(watchRepositoryProvider);
  final reason = await pickReportReason(context);
  if (reason == null) return;
  try {
    try {
      await repo.report(id, reason);
    } on Object catch (e) {
      // A report carries a name: give it on the spot, then it goes.
      if (!needsProfile(e) || !context.mounted || !await showQuickProfile(context)) rethrow;
      await repo.report(id, reason);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.connectReportSent)));
    }
  } on Object catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(watchError(context, e))));
    }
  }
}

/// Link to a clip (see [appLink]).
String? clipLink(String id) => appLink(Routes.watchClip(id));

/// Share to WhatsApp or anywhere: title, reference, author and link. Falls back to the clipboard.
Future<void> shareClip(BuildContext context, WatchClip c) =>
    shareText(context, <String?>['${c.title} · ${c.authorName}', c.reference, clipLink(c.id)], subject: c.title);

String _compact(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(1)} M'
    : n >= 1000
        ? '${(n / 1000).toStringAsFixed(1)} k'
        : '$n';

class _Action extends StatelessWidget {
  const _Action({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.color = NafarBrand.ivory,
    this.flip = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final Color color;
  final bool flip;

  @override
  Widget build(BuildContext context) {
    Widget i =
        Icon(icon, size: 30, color: color, shadows: const <Shadow>[Shadow(blurRadius: 8, color: Color(0x80000000))]);
    if (flip) i = Transform.flip(flipX: true, child: i);
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Semantics(
        button: true,
        label: tooltip,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 56,
            child: Column(children: <Widget>[
              i,
              const SizedBox(height: 3),
              Text(label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: NafarBrand.ivory, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Comments of a clip, in a bottom sheet.
Future<void> showCommentsSheet(BuildContext context, WatchClip clip, {void Function(int count)? onCount}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CommentsSheet(clip: clip, onCount: onCount),
    );

class _CommentsSheet extends ConsumerStatefulWidget {
  const _CommentsSheet({required this.clip, this.onCount});

  final WatchClip clip;
  final void Function(int count)? onCount;

  @override
  ConsumerState<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends ConsumerState<_CommentsSheet> {
  final _text = TextEditingController();
  List<ClipComment>? _items;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await ref.read(watchRepositoryProvider).comments(widget.clip.id);
      if (mounted) setState(() => _items = items);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty) return;
    try {
      await ref.read(watchRepositoryProvider).addComment(widget.clip.id, body);
      _text.clear();
      await _load();
      widget.onCount?.call(_items?.length ?? 0);
    } on Object catch (e) {
      setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = _items;
    final me = ref.watch(myIdProvider).valueOrNull;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(NafarSpacing.lg),
            child: Text(l10n.watchComments, style: Theme.of(context).textTheme.titleMedium),
          ),
          Expanded(
            child: items == null
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                    ? Center(child: Text(l10n.watchNoComments, style: const TextStyle(color: NafarColors.textMuted)))
                    : ListView(children: <Widget>[
                        for (final c in items)
                          ListTile(
                            leading: InitialsAvatar(c.displayName, size: 36, ring: false),
                            title: Text(c.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(c.body),
                            trailing: c.canDelete || (me != null && c.userId != me)
                                ? PopupMenuButton<String>(
                                    key: Key('comment-menu-${c.id}'),
                                    tooltip: l10n.moreActions,
                                    onSelected: (v) async {
                                      if (v == 'block') {
                                        if (await confirmBlock(context, ref, c.userId, c.displayName)) await _load();
                                        return;
                                      }
                                      await ref.read(watchRepositoryProvider).deleteComment(c.id);
                                      await _load();
                                    },
                                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                                      if (c.canDelete)
                                        PopupMenuItem<String>(value: 'delete', child: Text(l10n.watchDelete)),
                                      if (me != null && c.userId != me)
                                        PopupMenuItem<String>(value: 'block', child: Text(l10n.blockAction)),
                                    ],
                                  )
                                : null,
                          ),
                      ]),
          ),
          if (_error != null) WatchErrorText(_error!),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(NafarSpacing.md),
              child: Row(children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('comment-field'),
                    controller: _text,
                    maxLength: 500,
                    decoration: InputDecoration(hintText: l10n.watchCommentHint, counterText: ''),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                IconButton(tooltip: l10n.watchSend, icon: const Icon(Icons.send), onPressed: _send),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
