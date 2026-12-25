import '../../learn/presentation/parcours.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/models/recite.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../mushaf/application/mushaf_controllers.dart';
import '../../quran_progress/application/progress_controller.dart';
import '../../watch/presentation/verse_panel.dart' show verseMark;
import '../../watch/presentation/watch_widgets.dart' show WatchErrorText;
import '../application/listen_controller.dart';
import '../application/recite_controller.dart';
import '../data/recite_repository.dart';
import 'lesson_screen.dart' show wordsOf;
import 'recite_notes.dart';

/// Red: another sound or a word left out. Gold: a length or a nasal sound to refine.
const _red = Color(0xFFFF7A6B);

/// "Tiens-moi ma leçon": the person recites from memory, the words appear as they are heard, and a dot
/// marks the ones to redo. Nothing moves and nothing sounds while they recite.
class ReciteScreen extends ConsumerStatefulWidget {
  const ReciteScreen({super.key, required this.surah, required this.first, required this.last});

  final int surah;
  final int first;
  final int last;

  @override
  ConsumerState<ReciteScreen> createState() => _ReciteScreenState();
}

class _ReciteScreenState extends ConsumerState<ReciteScreen> {
  late LessonKey _lesson = (surah: widget.surah, first: widget.first, last: widget.last);
  bool _shown = false;
  bool _known = false;

  /// The same screen on other verses (one to redo, or the whole lesson again).
  void _recite(int first, int last) {
    ref.read(listenProvider.notifier).stop();
    ref.read(reciteProvider(_lesson).notifier).reset();
    setState(() {
      _lesson = (surah: widget.surah, first: first, last: last);
      _known = false;
    });
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: AppTheme.live(),
        child: Builder(builder: (context) {
          final surahs = ref.watch(mushafSurahsProvider('hafs'));
          return surahs.when(
            loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
            error: (e, _) => Scaffold(appBar: AppBar(), body: Center(child: WatchErrorText(e))),
            data: (all) {
              final meta = all[widget.surah - 1];
              final first = _lesson.first.clamp(1, meta.ayahs);
              final last = _lesson.last.clamp(first, meta.ayahs);
              return _screen(context, meta, (surah: meta.number, first: first, last: last));
            },
          );
        }),
      );

  Widget _screen(BuildContext context, Surah meta, LessonKey lesson) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final text = ref.watch(surahTextProvider((surah: meta.number, verses: meta.ayahs, lang: lang)));
    final status = ref.watch(reciteAvailableProvider);
    final s = ref.watch(reciteProvider(lesson));
    final ctrl = ref.read(reciteProvider(lesson).notifier);
    final verses = text.valueOrNull?.verses
        .where((v) => v.number >= lesson.first && v.number <= lesson.last)
        .toList();
    final done = s.phase == RecitePhase.done;
    final busy = s.phase == RecitePhase.listening || s.phase == RecitePhase.finishing;
    return Scaffold(
      appBar: AppBar(
        title: Text(meta.nameTranslit),
        actions: <Widget>[
          if (!done)
            TextButton.icon(
              key: const Key('recite-show'),
              icon: Icon(_shown ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
              label: Text(_shown ? l10n.lessonHideText : l10n.lessonShowText),
              onPressed: () => setState(() => _shown = !_shown),
            ),
        ],
      ),
      body: verses == null
          ? Center(child: text.hasError ? WatchErrorText(text.error!) : const CircularProgressIndicator())
          : done
              ? _Results(
                  meta: meta,
                  lesson: lesson,
                  verses: verses,
                  state: s,
                  known: _known,
                  onRedo: _recite,
                  onRedoAll: () => _recite(widget.first, widget.last),
                  onKnown: () {
                    final progress = ref.read(progressProvider.notifier);
                    for (final v in verses) {
                      progress.learned((surah: meta.number, verse: v.number));
                    }
                    setState(() => _known = true);
                  },
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(
                      NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.xl),
                  children: <Widget>[
                    if (!busy) ...<Widget>[
                      Text(l10n.lessonReciteIntro, style: const TextStyle(height: 1.5)),
                      const SizedBox(height: NafarSpacing.lg),
                    ],
                    _HiddenText(verses: verses, state: s, shown: _shown),
                  ],
                ),
      bottomNavigationBar: done || verses == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.lg),
                child: busy ? _listening(l10n, s, ctrl) : _ready(l10n, s, ctrl, status),
              ),
            ),
    );
  }

  Widget _ready(AppLocalizations l10n, ReciteState s, ReciteController ctrl, AsyncValue<bool> status) {
    final ready = !status.isLoading && !status.hasError && status.valueOrNull == true;
    final problem = status.hasError ? ReciteProblem.other
        : status.valueOrNull == false ? ReciteProblem.offline : s.problem;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      if (problem != null) _Problem(problem),
      FilledButton.icon(
        key: const Key('recite-start'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        icon: const Icon(Icons.mic),
        label: Text(l10n.lessonReciteStart),
        onPressed: ready ? () => ctrl.start() : null,
      ),
      if (status.isLoading)
        const LinearProgressIndicator()
      else if (!ready)
        TextButton.icon(
          key: const Key('recite-refresh'),
          icon: const Icon(Icons.refresh),
          label: Text(l10n.retry),
          onPressed: () => ref.invalidate(reciteAvailableProvider),
        ),
      const SizedBox(height: NafarSpacing.md),
      Text(l10n.lessonPrivacy,
          textAlign: TextAlign.center, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 13)),
    ]);
  }

  Widget _listening(AppLocalizations l10n, ReciteState s, ReciteController ctrl) {
    final finishing = s.phase == RecitePhase.finishing;
    return Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
      Semantics(
        liveRegion: true,
        child: Text(
          finishing ? l10n.lessonFinishing : (s.lost ? l10n.lessonLost : l10n.lessonListening),
          key: const Key('recite-status'),
          textAlign: TextAlign.center,
          style: TextStyle(color: s.lost && !finishing ? NafarBrand.goldLight : NafarColors.onStageMuted),
        ),
      ),
      const SizedBox(height: NafarSpacing.md),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: <Widget>[
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('recite-hint'),
              icon: const Icon(Icons.lightbulb_outline, size: 20),
              label: Text(l10n.lessonHint),
              onPressed: finishing || s.complete ? null : ctrl.hint,
            ),
          ),
        ),
        _MicHalo(level: s.level, busy: finishing),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: const Key('recite-finish'),
              icon: const Icon(Icons.check, size: 20),
              label: Text(l10n.lessonFinish),
              onPressed: finishing ? null : ctrl.finish,
            ),
          ),
        ),
      ]),
    ]);
  }
}

class _Problem extends StatelessWidget {
  const _Problem(this.problem);

  final ReciteProblem problem;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Text(
        switch (problem) {
          ReciteProblem.microphone => l10n.lessonMicDenied,
          ReciteProblem.network => l10n.lessonNetwork,
          ReciteProblem.offline => l10n.lessonOffline,
          ReciteProblem.limit => l10n.lessonLimit,
          ReciteProblem.other => l10n.lessonProblem,
        },
        key: const Key('recite-problem'),
        textAlign: TextAlign.center,
        style: const TextStyle(color: NafarBrand.goldLight),
      ),
    );
  }
}

/// The microphone, with a ring that follows the voice: the sign that the app hears.
class _MicHalo extends StatelessWidget {
  const _MicHalo({required this.level, required this.busy});

  final double level;
  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 84,
        child: Center(
          child: Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: NafarBrand.gold,
              border: Border.all(color: NafarBrand.gold, width: 2),
              boxShadow: <BoxShadow>[
                BoxShadow(color: NafarBrand.gold.withValues(alpha: 0.35), spreadRadius: 12 * level.clamp(0, 1)),
              ],
            ),
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(18),
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: NafarBrand.navy))
                : const Icon(Icons.mic, color: NafarBrand.navy, size: 28),
          ),
        ),
      );
}

/// The passage, each word hidden until it is heard (or whispered, or the text is shown).
class _HiddenText extends StatelessWidget {
  const _HiddenText({required this.verses, required this.state, required this.shown});

  final List<Verse> verses;
  final ReciteState state;
  final bool shown;

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 2, children: <Widget>[
          for (final v in verses) ...<Widget>[
            for (final (i, w) in wordsOf(v).indexed)
              ReciteWord(
                key: Key('recite-word-${v.number}-$i'),
                text: w,
                status: state.verdicts[(verse: v.number, word: i)]?.status,
                visible: shown || state.hints.contains((verse: v.number, word: i)),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.xs),
              child: Text(verseMark(v.number),
                  style: NafarTypography.quranVerse.copyWith(fontSize: 22, color: NafarBrand.gold)),
            ),
          ],
        ]),
      );
}

/// One word and its dot. Without a verdict it is hidden (a line keeps its place) or dimmed.
class ReciteWord extends StatelessWidget {
  const ReciteWord({super.key, required this.text, required this.status, this.visible = false, this.onTap});

  final String text;
  final WordStatus? status;
  final bool visible;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hidden = status == null && !visible;
    final color = switch (status) {
      WordStatus.mistake => _red,
      WordStatus.refine => NafarBrand.goldLight,
      WordStatus.ok => NafarColors.onStage,
      null => hidden ? Colors.transparent : NafarColors.onStageMuted,
    };
    final dot = switch (status) {
      WordStatus.mistake => _red,
      WordStatus.refine => NafarBrand.gold,
      _ => Colors.transparent,
    };
    final word = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Container(
          width: 8,
          height: 8,
          key: dot == Colors.transparent ? null : Key('dot-${status!.name}'),
          decoration: BoxDecoration(shape: BoxShape.circle, color: dot),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(
                    width: 2, color: hidden ? NafarColors.onStageMuted.withValues(alpha: 0.35) : Colors.transparent)),
          ),
          child: ExcludeSemantics(
            excluding: hidden,
            child: Text(text,
                textDirection: TextDirection.rtl,
                style: NafarTypography.quranVerse.copyWith(color: color, height: 1.9)),
          ),
        ),
      ]),
    );
    return onTap == null
        ? word
        : InkWell(borderRadius: BorderRadius.circular(NafarSpacing.sm), onTap: onTap, child: word);
  }
}

/// After the recitation: what to redo, what was heard and how to say it, with the reciter's own voice.
class _Results extends ConsumerWidget {
  const _Results({
    required this.meta,
    required this.lesson,
    required this.verses,
    required this.state,
    required this.known,
    required this.onRedo,
    required this.onRedoAll,
    required this.onKnown,
  });

  final Surah meta;
  final LessonKey lesson;
  final List<Verse> verses;
  final ReciteState state;
  final bool known;
  final void Function(int first, int last) onRedo;
  final VoidCallback onRedoAll;
  final VoidCallback onKnown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final mistakes = state.count(WordStatus.mistake), refine = state.count(WordStatus.refine);
    final reciters = (ref.watch(mushafRecitersProvider('hafs')).valueOrNull ?? const <Reciter>[])
        .where((r) => r.perVerse)
        .toList();
    final chosen = ref.watch(chosenReciterProvider('hafs'));
    final reciter = reciters.where((r) => r.id == chosen).firstOrNull ??
        reciters.where((r) => r.style == 'muallim').firstOrNull ??
        reciters.firstOrNull;
    final listen = ref.watch(listenProvider);
    final stoppedAt = state.complete ? null : state.next;
    final toRedo = <Verse>[
      for (final v in verses)
        if (_wordsToRedo(v).isNotEmpty) v,
    ];
    final incomplete = !state.complete || state.problem != null;
    final perfect = !incomplete && mistakes == 0 && refine == 0;
    return ListView(
      key: const Key('recite-results'),
      padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.xxxl),
      children: <Widget>[
        if (incomplete)
          Text(l10n.lessonIncomplete, style: Theme.of(context).textTheme.titleLarge),
        if (!incomplete || mistakes > 0)
          Text(perfect ? l10n.lessonPerfect : l10n.lessonResultMistakes(mistakes),
            key: const Key('recite-summary'), style: Theme.of(context).textTheme.headlineSmall),
        if (toRedo.isNotEmpty) OutlinedButton.icon(icon: const Icon(Icons.bookmark_add_outlined),label: const Text('Ajouter ces versets au coach'),onPressed:(){
          ref.read(coachProvider).flag(toRedo.map((v)=>'${meta.number}:${v.number}'),DateTime.now());
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Versets ajoutés dans Mon parcours.')));
        }),
        if (refine > 0 || (!incomplete && !perfect))
          Padding(
            padding: const EdgeInsets.only(top: NafarSpacing.xs),
            child: Text(l10n.lessonResultRefine(refine), style: const TextStyle(color: NafarColors.onStageMuted)),
          ),
        if (stoppedAt != null)
          Padding(
            padding: const EdgeInsets.only(top: NafarSpacing.sm),
            child: Text(stoppedAt.word == 0 ? l10n.lessonStoppedAt(stoppedAt.verse) : l10n.lessonStoppedIn(stoppedAt.verse),
                key: const Key('recite-stopped')),
          ),
        if (state.problem != null)
          Padding(padding: const EdgeInsets.only(top: NafarSpacing.md), child: _Problem(state.problem!)),
        if (listen.error != null)
          Padding(
            padding: const EdgeInsets.only(top: NafarSpacing.sm),
            child: Text(l10n.mushafAudioError, style: const TextStyle(color: NafarBrand.goldLight)),
          ),
        const SizedBox(height: NafarSpacing.lg),
        for (final v in toRedo)
          _VerseToRedo(
            surah: meta.number,
            verse: v,
            state: state,
            words: _wordsToRedo(v),
            reciter: reciter,
            onRedo: () => onRedo(v.number, v.number),
          ),
        const SizedBox(height: NafarSpacing.sm),
        if (!state.complete && state.verdicts.isNotEmpty)
          FilledButton.icon(
            key: const Key('recite-resume'),
            icon: const Icon(Icons.mic),
            label: Text(l10n.lessonResume),
            onPressed: () => ref.read(reciteProvider(lesson).notifier).start(resume: true),
          ),
        if (perfect && state.complete) ...<Widget>[
          if (known)
            Text(l10n.lessonKnownDone, key: const Key('recite-known-done'))
          else
            FilledButton.icon(
              key: const Key('recite-known'),
              icon: const Icon(Icons.verified_outlined),
              label: Text(l10n.lessonKnown),
              onPressed: onKnown,
            ),
          const SizedBox(height: NafarSpacing.sm),
          OutlinedButton(key: const Key('recite-again'), onPressed: onRedoAll, child: Text(l10n.lessonRedoAll)),
        ] else
          FilledButton.icon(
            key: const Key('recite-again'),
            icon: const Icon(Icons.replay),
            label: Text(l10n.lessonRedoAll),
            onPressed: onRedoAll,
          ),
        const SizedBox(height: NafarSpacing.sm),
        TextButton(onPressed: () => context.pop(), child: Text(l10n.lessonBackToListen)),
        const SizedBox(height: NafarSpacing.md),
        Text(l10n.lessonCaution,
            textAlign: TextAlign.center, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 13)),
      ],
    );
  }

  List<int> _wordsToRedo(Verse v) => <int>[
        for (var i = 0; i < wordsOf(v).length; i++)
          if (state.verdicts[(verse: v.number, word: i)] case final w? when w.status != WordStatus.ok) i,
      ];
}

class _VerseToRedo extends ConsumerWidget {
  const _VerseToRedo({
    required this.surah,
    required this.verse,
    required this.state,
    required this.words,
    required this.reciter,
    required this.onRedo,
  });

  final int surah;
  final Verse verse;
  final ReciteState state;
  final List<int> words;
  final Reciter? reciter;
  final VoidCallback onRedo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final lowData = ref.watch(lowDataProvider);
    final r = reciter;
    // asked now, so that a tap on a word plays it at once
    final times = r == null
        ? const <WordTime>[]
        : ref
                .watch(wordTimesProvider((reciter: r.id, surah: surah, verse: verse.number, lowData: lowData)))
                .valueOrNull ??
            const <WordTime>[];

    void hear([int? word]) => ref.read(listenProvider.notifier).play(clipsFor(
          r!, surah, verse.number, verse.number,
          part: word == null ? null : WordRange((verse: verse.number, word: word), (verse: verse.number, word: word)),
          times: <int, List<WordTime>>{verse.number: times},
          lowData: lowData,
        ));

    final all = wordsOf(verse);
    return Container(
      key: Key('recite-redo-${verse.number}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      padding: const EdgeInsets.all(NafarSpacing.lg),
      decoration:
          BoxDecoration(color: NafarColors.stageSurface, borderRadius: BorderRadius.circular(NafarRadius.card)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Directionality(
          textDirection: TextDirection.rtl,
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
            for (final (i, w) in all.indexed)
              ReciteWord(
                text: w,
                status: state.verdicts[(verse: verse.number, word: i)]?.status,
                visible: true,
              ),
            Text(verseMark(verse.number),
                style: NafarTypography.quranVerse.copyWith(fontSize: 22, color: NafarBrand.gold)),
          ]),
        ),
        const SizedBox(height: NafarSpacing.sm),
        for (final i in words)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: NafarSpacing.xs),
            child: Row(children: <Widget>[
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(all[i],
                      textDirection: TextDirection.rtl,
                      style: NafarTypography.quranVerse.copyWith(fontSize: 22, height: 1.8)),
                  for (final n in state.verdicts[(verse: verse.number, word: i)]!.notes)
                    Text(noteText(l10n, n), style: const TextStyle(height: 1.45)),
                ]),
              ),
              if (r != null && times.isNotEmpty)
                IconButton(
                  key: Key('recite-hear-${verse.number}-$i'),
                  tooltip: l10n.lessonHearWord,
                  icon: const Icon(Icons.volume_up_outlined, color: NafarBrand.gold),
                  onPressed: () => hear(i),
                ),
            ]),
          ),
        const SizedBox(height: NafarSpacing.sm),
        Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.xs, children: <Widget>[
          if (r != null)
            OutlinedButton.icon(
              key: Key('recite-hear-verse-${verse.number}'),
              icon: const Icon(Icons.play_arrow),
              label: Text(l10n.lessonHearVerse),
              onPressed: hear,
            ),
          OutlinedButton.icon(
            key: Key('recite-redo-verse-${verse.number}'),
            icon: const Icon(Icons.mic_none),
            label: Text(l10n.lessonRedoVerse),
            onPressed: onRedo,
          ),
        ]),
      ]),
    );
  }
}
