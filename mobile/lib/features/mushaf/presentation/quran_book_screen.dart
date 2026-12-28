import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/theme/tokens.dart';
import '../../watch/presentation/verse_panel.dart' show verseMark;
import '../../watch/presentation/watch_widgets.dart';
import '../../offline/application/downloads_controller.dart';
import '../../quran_progress/application/progress_controller.dart';
import '../../quran_progress/presentation/progress_screen.dart' show MemoButtons;
import '../application/book_controllers.dart';
import '../application/mushaf_controllers.dart';

const _paper = Color(0xFFFBF5E6);
const _paperEdge = Color(0xFFEADFC4);
const _ink = Color(0xFF1B1A14);
const _night = NafarBrand.navy;

/// The Quran as a book: it opens in a burst of light, its 604 pages (Madani mushaf, Hafs) turn
/// like paper, and a touched verse lights up with its meaning in French, English or Wolof, a human
/// reciter, and a "repeat" to learn it by heart. Verified text only, never generated; no Warsh
/// text exists yet, so the book is Hafs and Warsh is listened to from the surah list.
/// A part of the book to read (a juz shared in a group): its pages, and what to do as they turn.
class BookPassage {
  const BookPassage({required this.title, required this.first, required this.last, this.onPage, this.footer});
  final String title;
  final int first;
  final int last;

  /// Told when a page of the passage opens.
  final ValueChanged<int>? onPage;

  /// Shown under the last page.
  final WidgetBuilder? footer;
}

class QuranBookScreen extends ConsumerStatefulWidget {
  const QuranBookScreen({super.key, this.initialPage, this.passage});

  /// Only these pages, already open (the volume was opened before).
  final BookPassage? passage;

  /// The page to open on (default: the page last read).
  final int? initialPage;

  @override
  ConsumerState<QuranBookScreen> createState() => _QuranBookScreenState();
}

class _QuranBookScreenState extends ConsumerState<QuranBookScreen> with TickerProviderStateMixin {
  late final AnimationController _open = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1700), value: widget.passage == null ? 0 : 1);
  late final AnimationController _float = AnimationController(vsync: this, duration: const Duration(seconds: 4));
  late final AnimationController _flip = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  late int _page = _startPage();
  int? _target;
  double _dragged = 0;
  VerseRef? _selected;
  String? _lang;

  bool get _opened => _open.isCompleted;

  int _startPage() {
    final int last = ref.read(lastBookPageProvider);
    final int? asked = widget.initialPage;
    return (asked ?? last).clamp(_first, _last);
  }

  int get _first => widget.passage?.first ?? 1;
  int get _last => widget.passage?.last ?? ref.read(mushafIndexProvider).valueOrNull?.pages ?? 604;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A gentle hover while the book is closed, unless the person asked for less motion.
    if (!_open.isAnimating && !_opened && !MediaQuery.disableAnimationsOf(context) && !_float.isAnimating) {
      _float.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _open.dispose();
    _float.dispose();
    _flip.dispose();
    super.dispose();
  }

  void _openBook() {
    if (_open.isAnimating || _opened) return;
    _float.stop();
    _open.forward().then((_) {
      if (mounted) setState(() {});
    });
    _recordPage(_page);
  }

  // ---------------------------------------------------------------- turning pages
  /// Turns to [page]: the current page lifts from its outer edge and swings over the spine (on
  /// the right, as in every mushaf), or the previous one comes back down over it.
  Future<void> _goTo(int page, {double from = 0}) async {
    page = page.clamp(_first, _last);
    if (page == _page || !_opened) return;
    if (_target != page) setState(() => _target = page);
    if (MediaQuery.disableAnimationsOf(context)) {
      _flip.value = 1;
    } else {
      await _flip.forward(from: from);
    }
    if (!mounted) return;
    setState(() {
      _page = page;
      _target = null;
      _flip.value = 0;
    });
    // A shared juz does not move the bookmark of the person's own reading.
    if (widget.passage == null) ref.read(lastBookPageProvider.notifier).state = page;
    _recordPage(page);
    widget.passage?.onPage?.call(page);
  }

  /// Counts the page for today's goal and keeps it as the place to resume.
  void _recordPage(int page) {
    final first = ref.read(mushafPageProvider(page)).valueOrNull?.verses.firstOrNull?.ref;
    ref.read(progressProvider.notifier).readPage(page, first);
  }

  void _onDragStart(DragStartDetails _) => _dragged = 0;

  void _onDragUpdate(DragUpdateDetails d, double width) {
    if (!_opened || (_flip.isAnimating && _dragged == 0)) return;
    _dragged += d.delta.dx;
    // Arabic books turn from left to right: dragging right goes forward.
    final next = _dragged > 0 ? _page + 1 : _page - 1;
    if (next < _first || next > _last) return;
    if (_target != next) setState(() => _target = next);
    _flip.value = (_dragged.abs() / width).clamp(0.0, 1.0);
  }

  Future<void> _onDragEnd(DragEndDetails d) async {
    final target = _target;
    if (target == null || _dragged == 0) return;
    final fling = d.primaryVelocity ?? 0;
    final goes = _flip.value > 0.28 || (fling.abs() > 400 && fling.sign == _dragged.sign);
    _dragged = 0;
    if (goes) {
      await _goTo(target, from: _flip.value);
    } else {
      await _flip.reverse();
      if (mounted) setState(() => _target = null);
    }
  }

  // ---------------------------------------------------------------- verses and sound
  void _select(VerseRef v) {
    setState(() => _selected = _selected == v ? null : v);
    if (_selected == null) return;
    ref.read(progressProvider.notifier).readVerse(v, page: _page);
    // A downloaded surah plays from the phone: make it ready before the tap on "listen".
    final dl = ref.read(downloadsProvider);
    for (final d in dl.surahs.values.where((d) => d.surah == v.surah)) {
      unawaited(ref.read(downloadsProvider.notifier).prepareSurah(d.surah, d.reciterId));
    }
  }

  Reciter? _reciter() {
    final list = ref.read(mushafRecitersProvider('hafs')).valueOrNull ?? const <Reciter>[];
    final chosen = ref.read(chosenReciterProvider('hafs'));
    return list.where((r) => r.id == chosen).firstOrNull ?? list.firstOrNull;
  }

  Future<void> _recite(VerseRef from, int verses) async {
    final r = _reciter();
    if (r == null) return;
    await ref.read(bookAudioProvider.notifier).recite(r, from, verses, lowData: ref.read(lowDataProvider));
  }

  Future<void> _contents(BuildContext context) async {
    final index = ref.read(mushafIndexProvider).valueOrNull;
    if (index == null) return;
    final page = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _night,
      builder: (_) => _Contents(index: index),
    );
    if (page != null) await _goTo(page);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final index = ref.watch(mushafIndexProvider);
    final audio = ref.watch(bookAudioProvider);
    _lang ??= switch (Localizations.localeOf(context).languageCode) { 'en' => 'en', 'wo' => 'wo', _ => 'fr' };
    // The page follows the reciter.
    ref.listen<BookAudioState>(bookAudioProvider, (prev, next) {
      final cur = next.current;
      final idx = ref.read(mushafIndexProvider).valueOrNull;
      if (cur == null || idx == null || next.mode != BookAudioMode.recitation || cur == prev?.current) return;
      final p = idx.pageOf(cur);
      if (p != _page && _target == null) _goTo(p);
    });
    for (final p in <int>[_page - 1, _page + 1]) {
      if (_opened && p >= _first && p <= _last) ref.watch(mushafPageProvider(p)); // ready before the page turns
    }
    return Scaffold(
      backgroundColor: _night,
      body: Stack(fit: StackFit.expand, children: <Widget>[
        Image.asset('assets/images/quran-night.webp', fit: BoxFit.cover),
        SafeArea(
          child: Column(children: <Widget>[
            _TopBar(
              page: _page,
              pages: index.valueOrNull?.pages ?? 604,
              opened: _opened,
              passage: widget.passage,
              onContents: () => _contents(context),
            ),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final w = math.min(box.maxWidth - 2 * NafarSpacing.lg, (box.maxHeight - 8) * 0.68);
                final size = Size(w, w / 0.68);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: _onDragStart,
                  onHorizontalDragUpdate: (d) => _onDragUpdate(d, size.width),
                  onHorizontalDragEnd: _onDragEnd,
                  child: Center(
                    child: AnimatedBuilder(
                      animation: Listenable.merge(<Listenable>[_open, _float, _flip]),
                      builder: (context, _) => _Book(
                        size: size,
                        open: _open.value,
                        float: _float.value,
                        flip: _flip.value,
                        page: _page,
                        target: _target,
                        selected: _selected,
                        playing: audio.current,
                        onVerse: _select,
                        onOpen: _openBook,
                      ),
                    ),
                  ),
                );
              }),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: !_opened
                  ? Padding(
                      key: const Key('book-closed-hint'),
                      padding: const EdgeInsets.all(NafarSpacing.lg),
                      child: TextButton.icon(
                        key: const Key('book-open'),
                        onPressed: _openBook,
                        icon: const Icon(Icons.auto_stories, color: NafarBrand.goldLight),
                        label: Text(l10n.bookTapToOpen, style: const TextStyle(color: NafarBrand.goldLight)),
                      ),
                    )
                  : _selected != null
                      ? _LightPanel(
                          key: ValueKey<VerseRef>(_selected!),
                          verse: _selected!,
                          page: _page,
                          lang: _lang!,
                          onLang: (l) => setState(() => _lang = l),
                          onClose: () => setState(() => _selected = null),
                          onRecite: (verses) => _recite(_selected!, verses),
                          onRepeat: () {
                            final r = _reciter();
                            if (r != null) {
                              ref.read(bookAudioProvider.notifier)
                                  .repeat(r, _selected!, lowData: ref.read(lowDataProvider));
                            }
                          },
                        )
                      : _PageControls(
                          key: const Key('book-controls'),
                          page: _page,
                          first: _first,
                          pages: _last,
                          onPage: _goTo,
                          onListen: () {
                            final p = ref.read(mushafPageProvider(_page)).valueOrNull;
                            if (p == null || p.verses.isEmpty) return;
                            final first = p.verses.first;
                            _recite(first.ref, p.surah(first.surah).ayahs);
                          },
                        ),
            ),
            if (widget.passage?.footer case final WidgetBuilder footer when _page == _last && _selected == null)
              footer(context),
          ]),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ the book itself
class _Book extends StatelessWidget {
  const _Book({
    required this.size,
    required this.open,
    required this.float,
    required this.flip,
    required this.page,
    required this.target,
    required this.selected,
    required this.playing,
    required this.onVerse,
    required this.onOpen,
  });

  final Size size;
  final double open;
  final double float;
  final double flip;
  final int page;
  final int? target;
  final VerseRef? selected;
  final VerseRef? playing;
  final ValueChanged<VerseRef> onVerse;
  final VoidCallback onOpen;

  static double _seg(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);

  Widget _pageOf(int n) => SizedBox.fromSize(
        size: size,
        child: _PaperPage(page: n, selected: selected, playing: playing, onVerse: onVerse),
      );

  @override
  Widget build(BuildContext context) {
    // Opening: the book comes flat and close (0-0.4), the cover swings open on its spine (0.25-0.8),
    // and light pours out of the pages (0.35-1).
    final settle = Curves.easeInOutCubic.transform(_seg(open, 0, 0.4));
    final swing = Curves.easeInOutCubic.transform(_seg(open, 0.25, 0.8));
    final light = math.sin(math.pi * _seg(open, 0.35, 1));
    final hover = (1 - settle) * (float - 0.5);
    // Once flat, no perspective of its own: the turning cover and pages bring theirs.
    final tilt = Matrix4.identity()
      ..setEntry(3, 2, 0.0012 * (1 - settle))
      ..translate(0.0, hover * 14)
      ..rotateX((1 - settle) * 0.16)
      ..rotateY((1 - settle) * -0.38 + hover * 0.06)
      ..scale(0.82 + 0.18 * settle);

    final pages = <Widget>[];
    final t = target;
    if (open < 1 || t == null) {
      pages.add(_pageOf(page));
    } else if (t > page) {
      // Forward: the next page waits underneath, the current one lifts away.
      pages
        ..add(_Shaded(shade: 0.35 * (1 - flip), child: _pageOf(t)))
        ..add(_Turning(angle: flip * math.pi / 2, child: _pageOf(page)));
    } else {
      // Back: the previous page comes down over the current one.
      pages
        ..add(_Shaded(shade: 0.35 * flip, child: _pageOf(page)))
        ..add(_Turning(angle: (1 - flip) * math.pi / 2, child: _pageOf(t)));
    }

    return Transform(
      alignment: Alignment.center,
      transform: tilt,
      child: SizedBox.fromSize(
        size: size,
        child: Stack(clipBehavior: Clip.none, children: <Widget>[
          // A soft golden halo around the book.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                boxShadow: <BoxShadow>[
                  BoxShadow(color: NafarBrand.gold.withValues(alpha: 0.18 + 0.25 * light), blurRadius: 60 + 60 * light,
                      spreadRadius: 4 + 20 * light),
                  const BoxShadow(color: Color(0x99000000), blurRadius: 30, offset: Offset(0, 18)),
                ],
              ),
            ),
          ),
          // The thickness of the pages, seen on the outer edge while the book is closed.
          if (open < 1)
            Positioned(
              left: -6 * (1 - settle),
              top: 4,
              bottom: 4,
              width: 10,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: <Color>[_paperEdge, _paper, _paperEdge, _paper]),
                  borderRadius: BorderRadius.horizontal(left: Radius.circular(3)),
                ),
              ),
            ),
          ...pages,
          if (open < 1)
            _Turning(
              angle: swing * math.pi / 2,
              away: true,
              child: GestureDetector(
                key: const Key('book-cover'),
                onTap: onOpen,
                child: const _Cover(),
              ),
            ),
          if (light > 0.01)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      colors: <Color>[
                        const Color(0xFFFFF4D6).withValues(alpha: 0.85 * light),
                        NafarBrand.goldLight.withValues(alpha: 0.35 * light),
                        Colors.transparent,
                      ],
                      stops: const <double>[0, 0.45, 1],
                      radius: 0.9,
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// A sheet turning on the spine (the right edge), [angle] from 0 (flat) to pi/2 (on its edge),
/// darker as it rises. Pages lift towards the reader; the cover opens away, like a door.
class _Turning extends StatelessWidget {
  const _Turning({required this.angle, required this.child, this.away = false});

  final double angle;
  final Widget child;
  final bool away;

  @override
  Widget build(BuildContext context) {
    if (angle >= math.pi / 2 - 0.001) return const SizedBox.shrink();
    final rise = angle / (math.pi / 2);
    return Transform(
      alignment: Alignment.centerRight,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.0009)
        ..rotateY(away ? angle : -angle),
      child: Stack(fit: StackFit.passthrough, children: <Widget>[
        child,
        if (rise > 0)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: <Color>[
                      Colors.white.withValues(alpha: 0.18 * rise),
                      Colors.black.withValues(alpha: 0.32 * rise),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _Shaded extends StatelessWidget {
  const _Shaded({required this.shade, required this.child});

  final double shade;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.passthrough, children: <Widget>[
        child,
        if (shade > 0)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    colors: <Color>[Colors.black.withValues(alpha: shade), Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
      ]);
}

class _Cover extends StatelessWidget {
  const _Cover();

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(8), right: Radius.circular(3)),
        child: Stack(fit: StackFit.expand, children: <Widget>[
          Image.asset('assets/images/quran-cover.webp', fit: BoxFit.cover),
          // The spine, on the right.
          const Align(
            alignment: Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.07,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: <Color>[Color(0x00000000), Color(0x66000000), Color(0x22FFFFFF)]),
                ),
              ),
            ),
          ),
        ]),
      );
}

// ------------------------------------------------------------------ one page of the mushaf
class _PaperPage extends ConsumerWidget {
  const _PaperPage({required this.page, required this.selected, required this.playing, required this.onVerse});

  final int page;
  final VerseRef? selected;
  final VerseRef? playing;
  final ValueChanged<VerseRef> onVerse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(mushafPageProvider(page));
    return Container(
      key: Key('book-page-$page'),
      decoration: BoxDecoration(
        color: _paper,
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(6), right: Radius.circular(2)),
        gradient: const LinearGradient(
          begin: Alignment.centerRight,
          end: Alignment.centerLeft,
          colors: <Color>[Color(0xFFE3D6B5), _paper, _paper, Color(0xFFF3EAD3)],
          stops: <double>[0, 0.06, 0.9, 1],
        ),
      ),
      child: CustomPaint(
        painter: const _FramePainter(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 22, 10),
          child: data.when(
            loading: () => const Center(child: CircularProgressIndicator(color: NafarColors.primary)),
            error: (e, _) => Center(child: WatchErrorText(e)),
            data: (p) => _PageText(page: p, selected: selected, playing: playing, onVerse: onVerse),
          ),
        ),
      ),
    );
  }
}

/// The double gold frame of a mushaf page.
class _FramePainter extends CustomPainter {
  const _FramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Rect.fromLTRB(8, 6, size.width - 10, size.height - 6);
    final gold = Paint()
      ..color = NafarBrand.gold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawRRect(RRect.fromRectAndRadius(outer, const Radius.circular(4)), gold);
    canvas.drawRRect(RRect.fromRectAndRadius(outer.deflate(3.5), const Radius.circular(3)), gold..strokeWidth = 0.7);
    final dot = Paint()..color = NafarBrand.gold;
    for (final c in <Offset>[outer.topLeft, outer.topRight, outer.bottomLeft, outer.bottomRight]) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(math.pi / 4);
      canvas.drawRect(const Rect.fromLTWH(-3.5, -3.5, 7, 7), dot);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) => false;
}

class _Segment {
  _Segment(this.surah, this.verses);

  final PageSurah surah;
  final List<PageVerse> verses;
}

class _PageText extends StatefulWidget {
  const _PageText({required this.page, required this.selected, required this.playing, required this.onVerse});

  final MushafPage page;
  final VerseRef? selected;
  final VerseRef? playing;
  final ValueChanged<VerseRef> onVerse;

  @override
  State<_PageText> createState() => _PageTextState();
}

class _PageTextState extends State<_PageText> {
  final _taps = <VerseRef, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final t in _taps.values) {
      t.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _tap(VerseRef v) =>
      _taps.putIfAbsent(v, () => TapGestureRecognizer()..onTap = () => widget.onVerse(v));

  List<_Segment> get _segments {
    final out = <_Segment>[];
    for (final v in widget.page.verses) {
      if (out.isEmpty || out.last.surah.number != v.surah) out.add(_Segment(widget.page.surah(v.surah), <PageVerse>[]));
      out.last.verses.add(v);
    }
    return out;
  }

  TextStyle _quran(double size) => TextStyle(
        fontFamily: NafarTypography.quranFamily,
        fontFamilyFallback: NafarTypography.quranFallback,
        fontSize: size,
        height: 1.8,
        color: _ink,
      );

  TextSpan _verses(_Segment s, double size) {
    final base = _quran(size);
    return TextSpan(style: base, children: <InlineSpan>[
      for (final v in s.verses) ...<InlineSpan>[
        TextSpan(
          text: v.text,
          recognizer: _tap(v.ref),
          style: v.ref == widget.selected
              ? base.copyWith(
                  // The touched verse lights up.
                  background: Paint()
                    ..color = NafarBrand.goldLight.withValues(alpha: 0.75)
                    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3))
              : v.ref == widget.playing
                  ? base.copyWith(background: Paint()..color = NafarBrand.sage)
                  : null,
        ),
        TextSpan(
          text: ' ${verseMark(v.number)} ',
          recognizer: _tap(v.ref),
          style: base.copyWith(color: NafarColors.primary, fontSize: size * 0.82),
        ),
      ],
    ]);
  }

  /// The largest size at which the whole page fits (Quranic text is never cut).
  double _fit(List<_Segment> segs, double width, double height) {
    double heightAt(double size) {
      var h = 0.0;
      for (final s in segs) {
        if (s.surah.starts) h += _titleHeight(size);
        if (s.surah.basmala != null) h += size * 1.9;
        final tp = TextPainter(text: _verses(s, size), textDirection: TextDirection.rtl, textAlign: TextAlign.justify)
          ..layout(maxWidth: width);
        h += tp.height;
        tp.dispose();
      }
      return h;
    }

    var lo = 12.0, hi = 30.0;
    if (heightAt(lo) > height) return lo;
    for (var i = 0; i < 9; i++) {
      final mid = (lo + hi) / 2;
      if (heightAt(mid) <= height) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  static double _titleHeight(double size) => size * 1.9 + 8;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = widget.page;
    final segs = _segments;
    final head = TextStyle(color: NafarColors.primary.withValues(alpha: 0.8), fontSize: 11, fontWeight: FontWeight.w600);
    return Column(children: <Widget>[
      Row(children: <Widget>[
        Flexible(child: Text(l10n.bookJuz(p.juz), style: head, maxLines: 1, overflow: TextOverflow.clip)),
        const Spacer(),
        Flexible(
          child: Text(segs.isEmpty ? '' : segs.first.surah.nameAr, textDirection: TextDirection.rtl, maxLines: 1,
              overflow: TextOverflow.clip,
              style: head.copyWith(fontFamily: NafarTypography.quranFamily, fontSize: 14)),
        ),
      ]),
      const SizedBox(height: 4),
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          final size = _fit(segs, box.maxWidth, box.maxHeight - 2);
          return SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              for (final s in segs) ...<Widget>[
                if (s.surah.starts) _SurahTitle(surah: s.surah, height: _titleHeight(size)),
                if (s.surah.basmala != null)
                  SizedBox(
                    height: size * 1.9,
                    child: Center(
                      child: Text(s.surah.basmala!, key: Key('book-basmala-${s.surah.number}'),
                          textDirection: TextDirection.rtl, style: _quran(size)),
                    ),
                  ),
                RichText(
                  key: Key('book-text-${s.surah.number}'),
                  textDirection: TextDirection.rtl,
                  textAlign: TextAlign.justify,
                  text: _verses(s, size),
                ),
              ],
            ]),
          );
        }),
      ),
      _PageNumber(page: p.page),
    ]);
  }
}

class _SurahTitle extends StatelessWidget {
  const _SurahTitle({required this.surah, required this.height});

  final PageSurah surah;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
        key: Key('book-surah-title-${surah.number}'),
        height: height - 8,
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: NafarBrand.emerald,
          borderRadius: BorderRadius.circular(height),
          border: Border.all(color: NafarBrand.gold, width: 1.4),
          boxShadow: <BoxShadow>[BoxShadow(color: NafarBrand.gold.withValues(alpha: 0.25), blurRadius: 8)],
        ),
        alignment: Alignment.center,
        child: FittedBox(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('سُورَةُ ${surah.nameAr}', textDirection: TextDirection.rtl,
                style: const TextStyle(fontFamily: NafarTypography.quranFamily,
                    fontFamilyFallback: NafarTypography.quranFallback, color: NafarBrand.goldLight, fontSize: 22)),
          ),
        ),
      );
}

class _PageNumber extends StatelessWidget {
  const _PageNumber({required this.page});

  final int page;

  @override
  Widget build(BuildContext context) {
    const digits = '٠١٢٣٤٥٦٧٨٩';
    final ar = page.toString().split('').map((d) => digits[int.parse(d)]).join();
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: NafarBrand.gold, width: 0.8),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(ar, style: const TextStyle(fontFamily: NafarTypography.quranFamily,
          fontFamilyFallback: NafarTypography.quranFallback, fontSize: 12, height: 1.3, color: NafarColors.primary)),
    );
  }
}

// ------------------------------------------------------------------ around the book
class _TopBar extends ConsumerWidget {
  const _TopBar(
      {required this.page, required this.pages, required this.opened, required this.onContents, this.passage});

  final BookPassage? passage;

  final int page;
  final int pages;
  final bool opened;
  final VoidCallback onContents;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final reciters = ref.watch(mushafRecitersProvider('hafs')).valueOrNull ?? const <Reciter>[];
    final chosen = ref.watch(chosenReciterProvider('hafs'));
    final reciter = reciters.where((r) => r.id == chosen).firstOrNull ?? reciters.firstOrNull;
    const ivory = NafarBrand.ivory;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.xs),
      child: Row(children: <Widget>[
        const BackButton(color: ivory),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(passage?.title ?? l10n.bookTitle, style: const TextStyle(color: ivory, fontWeight: FontWeight.w700, fontSize: 16)),
            Text(
                passage != null
                    ? l10n.khatmPassage(page - passage!.first + 1, passage!.last - passage!.first + 1)
                    : opened
                        ? l10n.bookPage(page, pages)
                        : l10n.bookSubtitle,
                key: const Key('book-page-label'),
                style: TextStyle(color: ivory.withValues(alpha: 0.7), fontSize: 12)),
          ]),
        ),
        if (reciters.isNotEmpty)
          PopupMenuButton<Reciter>(
            key: const Key('book-reciter'),
            tooltip: l10n.mushafReciter,
            icon: const Icon(Icons.record_voice_over_outlined, color: ivory),
            onSelected: (r) => ref.read(chosenReciterProvider('hafs').notifier).state = r.id,
            itemBuilder: (_) => <PopupMenuEntry<Reciter>>[
              for (final r in reciters)
                CheckedPopupMenuItem<Reciter>(value: r, checked: r.id == reciter?.id, child: Text(r.name)),
            ],
          ),
        if (passage == null)
          IconButton(
            key: const Key('book-contents'),
            tooltip: l10n.bookContents,
            icon: const Icon(Icons.format_list_bulleted, color: ivory),
            onPressed: opened ? onContents : null,
          ),
      ]),
    );
  }
}

class _PageControls extends ConsumerWidget {
  const _PageControls(
      {super.key, this.first = 1, required this.page, required this.pages, required this.onPage, required this.onListen});

  final int first;

  final int page;
  final int pages;
  final ValueChanged<int> onPage;
  final VoidCallback onListen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final audio = ref.watch(bookAudioProvider);
    final ctrl = ref.read(bookAudioProvider.notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(NafarSpacing.md, 0, NafarSpacing.md, NafarSpacing.sm),
      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        if (audio.error != null)
          Text(l10n.mushafAudioError, key: const Key('book-audio-error'),
              style: const TextStyle(color: NafarBrand.goldLight)),
        Text(l10n.bookHint, style: TextStyle(color: NafarBrand.ivory.withValues(alpha: 0.75), fontSize: 12)),
        Row(children: <Widget>[
          IconButton.filled(
            key: const Key('book-listen'),
            style: IconButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
            tooltip: audio.playing ? l10n.mushafPause : l10n.bookListenPage,
            icon: Icon(audio.playing ? Icons.pause : Icons.play_arrow),
            onPressed: audio.playing ? ctrl.pause : (audio.active && audio.error == null ? ctrl.resume : onListen),
          ),
          // The slider runs right to left, like the book.
          Expanded(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Slider(
                key: const Key('book-slider'),
                value: page.toDouble(),
                min: first.toDouble(),
                max: pages.toDouble(),
                activeColor: NafarBrand.gold,
                inactiveColor: NafarBrand.ivory.withValues(alpha: 0.2),
                label: '$page',
                divisions: math.max(1, pages - first),
                onChanged: (_) {},
                onChangeEnd: (v) => onPage(v.round()),
              ),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// The light panel: the touched verse, its meaning, and how to hear and learn it.
class _LightPanel extends ConsumerWidget {
  const _LightPanel({
    super.key,
    required this.verse,
    required this.page,
    required this.lang,
    required this.onLang,
    required this.onClose,
    required this.onRecite,
    required this.onRepeat,
  });

  final VerseRef verse;
  final int page;
  final String lang;
  final ValueChanged<String> onLang;
  final VoidCallback onClose;
  final ValueChanged<int> onRecite;
  final VoidCallback onRepeat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = ref.watch(mushafPageProvider(page)).valueOrNull;
    final v = p?.verses.where((x) => x.ref == verse).firstOrNull;
    if (p == null || v == null) return const SizedBox.shrink();
    final surah = p.surah(verse.surah);
    final voices = ref.watch(meaningVoicesProvider).valueOrNull ?? const <MeaningVoice>[];
    final voice = voices.where((x) => x.lang == lang).firstOrNull;
    final audio = ref.watch(bookAudioProvider);
    final ctrl = ref.read(bookAudioProvider.notifier);
    final meaning = v.translations[lang];
    final hearing = audio.playing && audio.current == verse;
    return Container(
      key: const Key('book-light-panel'),
      margin: const EdgeInsets.fromLTRB(NafarSpacing.md, 0, NafarSpacing.md, NafarSpacing.sm),
      padding: const EdgeInsets.fromLTRB(NafarSpacing.lg, NafarSpacing.sm, NafarSpacing.sm, NafarSpacing.md),
      decoration: BoxDecoration(
        color: const Color(0xF20B2430),
        borderRadius: BorderRadius.circular(NafarRadius.card),
        border: Border.all(color: NafarBrand.gold.withValues(alpha: 0.6)),
        boxShadow: <BoxShadow>[BoxShadow(color: NafarBrand.gold.withValues(alpha: 0.25), blurRadius: 24)],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Row(children: <Widget>[
          const Icon(Icons.wb_sunny_outlined, color: NafarBrand.goldLight, size: 18),
          const SizedBox(width: NafarSpacing.sm),
          Expanded(
            child: Text(l10n.bookVerseRef(surah.nameTranslit, verse.verse),
                style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700)),
          ),
          IconButton(
            key: const Key('book-light-close'),
            tooltip: l10n.bookClose,
            icon: const Icon(Icons.close, color: NafarBrand.ivory, size: 20),
            onPressed: onClose,
          ),
        ]),
        Wrap(spacing: NafarSpacing.sm, children: <Widget>[
          for (final l in const <String>['fr', 'en', 'wo'])
            ChoiceChip(
              key: Key('book-lang-$l'),
              label: Text(switch (l) { 'en' => 'English', 'wo' => 'Wolof', _ => 'Français' }),
              selected: lang == l,
              onSelected: (_) => onLang(l),
            ),
        ]),
        const SizedBox(height: NafarSpacing.sm),
        // The verse itself, large, to read along and learn.
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 96),
          child: SingleChildScrollView(
            child: Text('${v.text} ${verseMark(v.number)}',
                key: const Key('book-light-verse'),
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.center,
                style: const TextStyle(fontFamily: NafarTypography.quranFamily,
                    fontFamilyFallback: NafarTypography.quranFallback, color: NafarBrand.goldLight, fontSize: 24,
                    height: 1.7)),
          ),
        ),
        if (v.transliteration != null) ...<Widget>[
          const SizedBox(height: NafarSpacing.xs),
          Text(v.transliteration!,
              key: const Key('book-phonetic'),
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: NafarBrand.goldLight, fontStyle: FontStyle.italic, height: 1.4)),
        ],
        const SizedBox(height: NafarSpacing.xs),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 96),
          child: SingleChildScrollView(
            child: Text(
              meaning ?? (lang == 'wo' ? l10n.bookNoWolof : l10n.bookNoTranslation),
              key: const Key('book-meaning'),
              style: TextStyle(color: NafarBrand.ivory.withValues(alpha: meaning == null ? 0.6 : 0.95), height: 1.45),
            ),
          ),
        ),
        const SizedBox(height: NafarSpacing.sm),
        MemoButtons(verse: verse, onDark: true),
        const SizedBox(height: NafarSpacing.xs),
        Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.xs, children: <Widget>[
          FilledButton.icon(
            key: const Key('book-recite'),
            style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
            onPressed: hearing && audio.mode == BookAudioMode.recitation ? ctrl.pause : () => onRecite(surah.ayahs),
            icon: Icon(hearing && audio.mode == BookAudioMode.recitation ? Icons.pause : Icons.play_arrow),
            label: Text(l10n.bookListenVerse),
          ),
          OutlinedButton.icon(
            key: const Key('book-repeat'),
            style: OutlinedButton.styleFrom(
                foregroundColor: NafarBrand.ivory,
                disabledForegroundColor: NafarBrand.ivory.withValues(alpha: 0.35),
                side: BorderSide(color: NafarBrand.ivory.withValues(alpha: 0.3))),
            onPressed: onRepeat,
            icon: const Icon(Icons.repeat),
            label: Text(l10n.bookRepeat(BookAudioController.repeatTimes)),
          ),
          OutlinedButton.icon(
            key: const Key('book-meaning-voice'),
            style: OutlinedButton.styleFrom(
                foregroundColor: NafarBrand.ivory,
                disabledForegroundColor: NafarBrand.ivory.withValues(alpha: 0.35),
                side: BorderSide(color: NafarBrand.ivory.withValues(alpha: 0.3))),
            onPressed: voice == null ? null : () => ctrl.meaning(voice, verse),
            icon: const Icon(Icons.record_voice_over_outlined),
            label: Text(l10n.bookMeaningVoice),
          ),
        ]),
        if (voice == null)
          Padding(
            padding: const EdgeInsets.only(top: NafarSpacing.xs),
            child: Text(l10n.bookNoVoice, key: const Key('book-no-voice'),
                style: TextStyle(color: NafarBrand.ivory.withValues(alpha: 0.6), fontSize: 12)),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: NafarSpacing.xs),
            child: Text(l10n.bookVoiceBy(voice.name, voice.translation, voice.source),
                style: TextStyle(color: NafarBrand.ivory.withValues(alpha: 0.6), fontSize: 12)),
          ),
      ]),
    );
  }
}

/// The surahs, each opening the book on its first page.
class _Contents extends ConsumerWidget {
  const _Contents({required this.index});

  final MushafIndex index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final surahs = ref.watch(mushafSurahsProvider('hafs'));
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (context, scroll) => surahs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: WatchErrorText(e, onDark: true)),
        data: (all) => ListView(controller: scroll, children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(NafarSpacing.lg),
            child: Text(l10n.bookContents,
                style: const TextStyle(color: NafarBrand.ivory, fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          for (final s in all)
            ListTile(
              key: Key('book-contents-${s.number}'),
              leading: Text('${s.number}', style: const TextStyle(color: NafarBrand.goldLight)),
              title: Text(s.nameTranslit, style: const TextStyle(color: NafarBrand.ivory)),
              subtitle: Text(l10n.bookPageShort(index.pageOf((surah: s.number, verse: 1))),
                  style: TextStyle(color: NafarBrand.ivory.withValues(alpha: 0.6))),
              trailing: Text(s.nameAr, textDirection: TextDirection.rtl,
                  style: const TextStyle(fontFamily: NafarTypography.quranFamily,
                      fontFamilyFallback: NafarTypography.quranFallback, color: NafarBrand.goldLight, fontSize: 20)),
              onTap: () => Navigator.of(context).pop(index.pageOf((surah: s.number, verse: 1))),
            ),
        ]),
      ),
    );
  }
}
