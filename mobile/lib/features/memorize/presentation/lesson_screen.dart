import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/models/recite.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../mushaf/application/mushaf_controllers.dart';
import '../../watch/presentation/verse_panel.dart' show verseMark;
import '../../watch/presentation/watch_widgets.dart' show WatchErrorText;
import '../application/listen_controller.dart';
import '../data/recite_repository.dart';
import 'passage_sheet.dart';

/// Verses in one lesson, at most (the server's limit).
const lessonMaxVerses = 60;

/// The words of a verse, as the server counts them.
List<String> wordsOf(Verse v) => v.text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// Learning a passage: it is recited as many times as asked, whole or only the words chosen by touch,
/// until the person feels ready to recite it.
class LessonScreen extends ConsumerStatefulWidget {
  const LessonScreen({super.key, required this.surah, this.first, this.last});

  final int surah;
  final int? first;
  final int? last;

  @override
  ConsumerState<LessonScreen> createState() => _LessonScreenState();
}

class _LessonScreenState extends ConsumerState<LessonScreen> {
  late int? _first = widget.first;
  late int? _last = widget.last;
  WordRange? _part;
  int _times = 2;
  bool _slow = false;
  bool _phonetic = false;

  ({int first, int last}) _range(Surah s) {
    final first = (_first ?? 1).clamp(1, s.ayahs);
    // a short surah is one lesson; a long one starts with its first verses
    final int last = (_last ?? (s.ayahs <= 11 ? s.ayahs : first + 4)).clamp(first, math.min<int>(s.ayahs, first + lessonMaxVerses - 1));
    return (first: first, last: last);
  }

  void _touch(WordRef w) => setState(() {
        final p = _part;
        // first touch: this word; second: up to that word; a touch on a finished choice starts again
        _part = p == null || !p.single
            ? WordRange(w, w)
            : p.from == w
                ? null
                : p.extendTo(w);
        ref.read(listenProvider.notifier).stop();
      });

  @override
  Widget build(BuildContext context) {
    final surahs = ref.watch(mushafSurahsProvider('hafs'));
    return surahs.when(
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(appBar: AppBar(), body: Center(child: WatchErrorText(e))),
      data: (all) => _lesson(context, all[widget.surah - 1]),
    );
  }

  Widget _lesson(BuildContext context, Surah meta) {
    final l10n = context.l10n;
    final range = _range(meta);
    final lang = Localizations.localeOf(context).languageCode;
    final text = ref.watch(surahTextProvider((surah: meta.number, verses: meta.ayahs, lang: lang)));
    final reciters = (ref.watch(mushafRecitersProvider('hafs')).valueOrNull ?? const <Reciter>[])
        .where((r) => r.perVerse)
        .toList();
    final chosen = ref.watch(chosenReciterProvider('hafs'));
    // the teacher's recitation, slow and clear, unless another reciter was chosen
    final reciter = reciters.where((r) => r.id == chosen).firstOrNull ??
        reciters.where((r) => r.style == 'muallim').firstOrNull ??
        reciters.firstOrNull;
    final lowData = ref.watch(lowDataProvider);
    final listen = ref.watch(listenProvider);

    // the places of the chosen words, asked as soon as they are touched (the sound must start in the tap)
    final part = _part;
    final times = <int, List<WordTime>>{};
    var locating = false, missing = false;
    if (part != null && reciter != null) {
      for (final v in <int>{part.from.verse, part.to.verse}) {
        final t = ref.watch(wordTimesProvider((reciter: reciter.id, surah: meta.number, verse: v, lowData: lowData)));
        locating |= t.isLoading;
        missing |= t.hasError || (t.hasValue && t.requireValue.isEmpty);
        times[v] = t.valueOrNull ?? const <WordTime>[];
      }
    }

    void play() => ref.read(listenProvider.notifier).play(
        clipsFor(reciter!, meta.number, range.first, range.last, part: part, times: times, lowData: lowData),
        times: _times, speed: _slow ? 0.75 : 1);

    return Scaffold(
      appBar: AppBar(title: Text(meta.nameTranslit), actions: <Widget>[
        IconButton(
          key: const Key('lesson-phonetic'),
          tooltip: l10n.lessonPhonetic,
          isSelected: _phonetic,
          icon: const Icon(Icons.abc),
          onPressed: () => setState(() => _phonetic = !_phonetic),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(end: NafarSpacing.gutter),
          child: Center(
            child: Text(meta.nameAr,
                textDirection: TextDirection.rtl,
                style: const TextStyle(fontFamily: NafarTypography.quranFamily,
                    fontFamilyFallback: NafarTypography.quranFallback, fontSize: 22)),
          ),
        ),
      ]),
      body: text.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: WatchErrorText(e)),
        data: (p) => ListView(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.xl),
          children: <Widget>[
            if (meta.ayahs > 1)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('lesson-passage'),
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text(l10n.lessonPassage(range.first, range.last)),
                  onPressed: () async {
                    final r = await showPassageSheet(context, meta, range.first, range.last);
                    if (r == null || !mounted) return;
                    ref.read(listenProvider.notifier).stop();
                    setState(() {
                      _first = r.first;
                      _last = r.last;
                      _part = null;
                    });
                  },
                ),
              ),
            Text(l10n.lessonTouchHint, style: const TextStyle(color: NafarColors.textMuted)),
            const SizedBox(height: NafarSpacing.md),
            for (final v in p.verses.where((v) => v.number >= range.first && v.number <= range.last))
              _LessonVerse(
                verse: v,
                current: listen.active && listen.verse == v.number,
                part: part,
                phonetic: _phonetic,
                onWord: _touch,
              ),
            const SizedBox(height: NafarSpacing.md),
            Text(l10n.versesSource(p.source), style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      bottomNavigationBar: reciter == null || !text.hasValue
          ? null
          : _LessonBar(
              reciter: reciter,
              reciters: reciters,
              listen: listen,
              part: part,
              locating: locating,
              missing: missing,
              times: _times,
              slow: _slow,
              onPlay: play,
              onReciter: (r) {
                ref.read(listenProvider.notifier).stop();
                ref.read(chosenReciterProvider('hafs').notifier).state = r.id;
              },
              onTimes: (n) => setState(() => _times = n),
              onSlow: (v) => setState(() => _slow = v),
              onClear: () {
                ref.read(listenProvider.notifier).stop();
                setState(() => _part = null);
              },
              onRecite: () {
                ref.read(listenProvider.notifier).stop();
                context.push(Routes.lessonRecite(meta.number, range.first, range.last));
              },
            ),
    );
  }
}

class _LessonVerse extends StatelessWidget {
  const _LessonVerse({required this.verse, required this.current, required this.part, required this.phonetic,
      required this.onWord});

  final Verse verse;
  final bool current;
  final WordRange? part;
  final bool phonetic;
  final ValueChanged<WordRef> onWord;

  @override
  Widget build(BuildContext context) {
    final words = wordsOf(verse);
    return Container(
      key: Key('lesson-verse-${verse.number}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.sm),
      padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.sm, vertical: NafarSpacing.xs),
      decoration: BoxDecoration(
        color: current ? NafarColors.primary.withValues(alpha: 0.07) : null,
        borderRadius: BorderRadius.circular(NafarRadius.sm),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Directionality(
          textDirection: TextDirection.rtl,
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
            for (var i = 0; i < words.length; i++)
              _Word(
                key: Key('lesson-word-${verse.number}-$i'),
                text: words[i],
                chosen: part?.contains((verse: verse.number, word: i)) ?? false,
                onTap: () => onWord((verse: verse.number, word: i)),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.xs),
              child: Text(verseMark(verse.number),
                  style: NafarTypography.quranVerse.copyWith(fontSize: 22, color: NafarColors.warning)),
            ),
          ]),
        ),
        if (phonetic && verse.transliteration != null)
          Padding(
            padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
            child: Text(verse.transliteration!,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontStyle: FontStyle.italic, color: NafarColors.primary, height: 1.5)),
          ),
      ]),
    );
  }
}

class _Word extends StatelessWidget {
  const _Word({super.key, required this.text, required this.chosen, required this.onTap});

  final String text;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: chosen,
        child: InkWell(
          borderRadius: BorderRadius.circular(NafarSpacing.sm),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: chosen ? NafarBrand.gold.withValues(alpha: 0.32) : null,
              borderRadius: BorderRadius.circular(NafarSpacing.sm),
            ),
            child: Text(text, textDirection: TextDirection.rtl, style: NafarTypography.quranVerse),
          ),
        ),
      );
}

class _LessonBar extends StatelessWidget {
  const _LessonBar({
    required this.reciter,
    required this.reciters,
    required this.listen,
    required this.part,
    required this.locating,
    required this.missing,
    required this.times,
    required this.slow,
    required this.onPlay,
    required this.onReciter,
    required this.onTimes,
    required this.onSlow,
    required this.onClear,
    required this.onRecite,
  });

  final Reciter reciter;
  final List<Reciter> reciters;
  final ListenState listen;
  final WordRange? part;
  final bool locating;
  final bool missing;
  final int times;
  final bool slow;
  final VoidCallback onPlay;
  final ValueChanged<Reciter> onReciter;
  final ValueChanged<int> onTimes;
  final ValueChanged<bool> onSlow;
  final VoidCallback onClear;
  final VoidCallback onRecite;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    return Consumer(builder: (context, ref, _) {
      final ctrl = ref.read(listenProvider.notifier);
      return Material(
        elevation: 12,
        color: NafarColors.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.md),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              if (listen.error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
                  child: Text(l10n.mushafAudioError, key: const Key('lesson-audio-error'),
                      style: const TextStyle(color: NafarColors.danger)),
                ),
              if (part != null && (locating || missing))
                Padding(
                  padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
                  child: Text(locating ? l10n.lessonWordsLoading : l10n.lessonWordsUnavailable,
                      key: const Key('lesson-words-note'), style: small),
                ),
              Row(children: <Widget>[
                Expanded(
                  child: PopupMenuButton<Reciter>(
                    key: const Key('lesson-reciter'),
                    tooltip: l10n.mushafReciter,
                    onSelected: onReciter,
                    itemBuilder: (_) => <PopupMenuEntry<Reciter>>[
                      for (final r in reciters)
                        CheckedPopupMenuItem<Reciter>(value: r, checked: r.id == reciter.id, child: Text(r.name)),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: NafarSpacing.sm),
                      child: Row(children: <Widget>[
                        Flexible(child: Text(reciter.name, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600))),
                        const Icon(Icons.arrow_drop_down),
                      ]),
                    ),
                  ),
                ),
                PopupMenuButton<int>(
                  key: const Key('lesson-times'),
                  onSelected: onTimes,
                  itemBuilder: (_) => <PopupMenuEntry<int>>[
                    for (final n in const <int>[1, 2, 3, 5, 10, 20])
                      CheckedPopupMenuItem<int>(value: n, checked: n == times, child: Text('$n ×')),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(NafarSpacing.sm),
                    child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                      const Icon(Icons.repeat, size: 20),
                      const SizedBox(width: NafarSpacing.xs),
                      Text('$times ×', semanticsLabel: l10n.lessonTimes(times),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
                IconButton(
                  key: const Key('lesson-slow'),
                  tooltip: l10n.lessonSlow,
                  isSelected: slow,
                  icon: const Icon(Icons.slow_motion_video),
                  onPressed: () => onSlow(!slow),
                ),
              ]),
              const SizedBox(height: NafarSpacing.xs),
              Row(children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('lesson-play'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(NafarTouch.primaryButton)),
                    icon: Icon(listen.playing ? Icons.pause : Icons.play_arrow),
                    label: Text(listen.active
                        ? l10n.lessonRound(listen.round, listen.rounds)
                        : part == null
                            ? l10n.lessonListen
                            : l10n.lessonRepeatPart),
                    onPressed: listen.active ? ctrl.toggle : (part != null && locating ? null : onPlay),
                  ),
                ),
                if (listen.active)
                  IconButton(
                    key: const Key('lesson-stop'),
                    tooltip: l10n.lessonStop,
                    icon: const Icon(Icons.stop),
                    onPressed: ctrl.stop,
                  )
                else if (part != null)
                  IconButton(
                    key: const Key('lesson-clear'),
                    tooltip: l10n.lessonClearPart,
                    icon: const Icon(Icons.close),
                    onPressed: onClear,
                  ),
              ]),
              const SizedBox(height: NafarSpacing.sm),
              FilledButton.icon(
                key: const Key('lesson-recite'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(NafarTouch.primaryButton + 4)),
                icon: const Icon(Icons.mic),
                label: Text(l10n.lessonRecite),
                onPressed: onRecite,
              ),
            ]),
          ),
        ),
      );
    });
  }
}
