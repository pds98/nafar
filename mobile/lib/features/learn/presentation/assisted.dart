import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/mushaf.dart';
import '../../mushaf/data/mushaf_repository.dart';
import '../data/guide_3d.dart';
import '../data/learn_content.dart';
import '../data/prayer_times.dart';
import 'guide_3d_overlay.dart';
import 'learn_widgets.dart';

const cycles = <String, int>{
  'Subh · Fajr': 2,
  'Dhuhr · Tisbaar': 4,
  'Asr · Takkusaan': 4,
  'Maghrib · Timis': 3,
  'Icha · Gée': 4,
};

/// The prayer's name: both French and Wolof names where they are used, else the language's own.
String cycleLabel(BuildContext context, String name) => switch (learnLang(context)) {
      'fr' || 'wo' => name,
      _ => prayerName(context, Prayer.values[cycles.keys.toList().indexOf(name)]),
    };

/// What a step is. Its words on screen come from the app's language.
enum CueStep {
  opening, stand, recite, bow, rise, prostrate1, sit, prostrate2, sitMiddle, sitLast, tashahhud, salawat,
  salamRight, salamLeft, warmup;

  String label(AppLocalizations l) => switch (this) {
        opening => l.cueOpening,
        stand => l.cueStand,
        recite => 'Al-Fatiha', // where a recitation starts; its verses have their own title
        bow => l.cueBow,
        rise => l.cueRise,
        prostrate1 => l.cueProstrate1,
        sit => l.cueSit,
        prostrate2 => l.cueProstrate2,
        sitMiddle => l.cueSitMiddle,
        sitLast => l.cueSitLast,
        tashahhud => l.cueTashahhud,
        salawat => l.cueSalawat,
        salamRight => l.cueSalamRight,
        salamLeft => l.cueSalamLeft,
        warmup => l.cueWarmup,
      };
}

class PrayerCue {
  const PrayerCue(this.round, this.image, this.step, this.words, {this.surah = 0, this.verse = 0});
  final int round, surah, verse;
  final String image, words;
  final CueStep step;

  String title(AppLocalizations l) =>
      surah == 0 ? step.label(l) : '${surah == 1 ? 'Al-Fatiha' : 'Al-Ikhlas'} · $verse / ${surah == 1 ? 7 : 4}';
}

enum GuideMode { text, voice, both }

List<PrayerCue> lesson(int rounds) {
  const k = Formula.takbir;
  final out = <PrayerCue>[const PrayerCue(1, 's1', CueStep.opening, k)];
  for (var i = 1; i <= rounds; i++) {
    void add(String image, CueStep step, String words) => out.add(PrayerCue(i, image, step, words));
    if (i > 1) add('s4', CueStep.stand, k);
    for (final s in <int>[1, if (i <= 2) 112]) {
      final n = s == 1 ? 7 : 4;
      for (var v = 1; v <= n; v++) {
        out.add(PrayerCue(i, 's2', CueStep.recite, '', surah: s, verse: v));
      }
    }
    add('s3', CueStep.bow, '$k، ${Formula.ruku}');
    add('s4', CueStep.rise, Formula.rise);
    add('s5', CueStep.prostrate1, '$k، ${Formula.sujud}');
    add('s6', CueStep.sit, k);
    add('s5', CueStep.prostrate2, '$k، ${Formula.sujud}');
    if (i == 2 || i == rounds) {
      add('s8', i == rounds ? CueStep.sitLast : CueStep.sitMiddle, k);
      add('s8', CueStep.tashahhud, Formula.tashahhud);
    }
  }
  out.addAll(<PrayerCue>[
    PrayerCue(rounds, 's8', CueStep.salawat, Formula.salawat),
    PrayerCue(rounds, 's9', CueStep.salamRight, Formula.salam),
    PrayerCue(rounds, 's9b', CueStep.salamLeft, Formula.salam),
  ]);
  return out;
}

int afterSurah(List<PrayerCue> cues, int i) {
  final s = cues[i].surah, round = cues[i].round;
  if (s == 0) return i + 1;
  while (i < cues.length && cues[i].surah == s && cues[i].round == round) {
    i++;
  }
  return i;
}

class Assisted extends ConsumerStatefulWidget {
  const Assisted({super.key});
  @override
  ConsumerState<Assisted> createState() => _AssistedState();
}

class _AssistedState extends ConsumerState<Assisted> {
  String name = cycles.keys.first;
  GuideMode mode = GuideMode.both;
  bool practice = false, playing = false;
  int index = -1, epoch = 0;
  String previous = "";
  List<PrayerCue> steps = <PrayerCue>[];
  final texts = <String, String>{};
  Reciter? reader;
  AudioPlayer? audio;
  FlutterTts? voice;
  String? warning;
  bool loading = false;

  AppLocalizations get l10n => context.l10n;

  Future<void> _load() async {
    if (loading) return;
    setState(() {
      loading = true;
      warning = null;
    });
    final dio = ref.read(dioProvider);
    try {
      final verified = <String, String>{};
      for (final s in <int>[1, 112]) {
        final r = await dio.get<Map<String, dynamic>>(
          '/quran/verses',
          queryParameters: <String, dynamic>{'surah': s, 'last': s == 1 ? 7 : 4, 'riwaya': 'hafs'},
        );
        if (r.data?['available'] != true || r.data?['riwaya'] != 'hafs' || r.data?['surah'] != s) {
          throw StateError('Passage indisponible');
        }
        for (final v in (r.data!['verses'] as List<dynamic>).cast<Map<String, dynamic>>()) {
          final number = v['number'] as int;
          final value = v['text'] as String;
          if (number < 1 || number > (s == 1 ? 7 : 4) || value.trim().isEmpty) {
            throw StateError('Référence invalide');
          }
          verified['$s:$number'] = value;
        }
      }
      if (verified.length != 11) throw StateError('Texte incomplet');
      texts.addAll(verified);
      final disk = await SharedPreferences.getInstance();
      await disk.setString('nafar.hafs.guide.v1', jsonEncode(verified));
    } on Object {
      try {
        final disk = await SharedPreferences.getInstance();
        final raw = disk.getString('nafar.hafs.guide.v1');
        if (raw != null) {
          final saved = (jsonDecode(raw) as Map<String, dynamic>).cast<String, String>();
          if (saved.length == 11 &&
              [
                for (final s in [1, 112])
                  for (var i = 1; i <= (s == 1 ? 7 : 4); i++) '$s:$i',
              ].every((k) => saved[k]?.isNotEmpty == true)) {
            texts.addAll(saved);
            if (mounted)
              setState(() {
                mode = GuideMode.text;
                warning = l10n.guidedOffline;
              });
            return;
          }
        }
      } catch (_) {}
      if (mounted) setState(() => warning = l10n.guidedNoVerses);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _stop() async {
    epoch++;
    if (mounted) setState(() => playing = false);
    await audio?.stop();
    await voice?.stop();
  }

  @override
  void dispose() {
    serial++;
    cancelWait();
    epoch++;
    unawaited(audio?.dispose());
    unawaited(voice?.stop().then<void>((_) {}));
    super.dispose();
  }

  Future<void> _prepare() async {
    if (playing) {
      await _stop();
      return;
    }
    final id = ++epoch;
    final lang = learnLang(context);
    final intro = '${learnTopic(lang, LearnIds.salat)!.intro} ${l10n.guidedIntention(cycleLabel(context, name))}';
    setState(() => playing = true);
    try {
      final t = voice ??= FlutterTts();
      // Phones have no Wolof voice: the French one reads it.
      await t.setLanguage(switch (lang) { 'en' => 'en-US', 'ar' => 'ar-SA', _ => 'fr-FR' });
      await t.setSpeechRate(0.38);
      await t.awaitSpeakCompletion(true);
      if (!mounted || epoch != id) return;
      await t.speak(intro);
    } on Object {
      if (mounted && epoch == id) setState(() => warning = l10n.guidedNoVoice);
    } finally {
      if (mounted && epoch == id) setState(() => playing = false);
    }
  }

  Future<void> _listen() async {
    if (playing) {
      await _stop();
      return;
    }
    final id = ++epoch;
    final cue = steps[index];
    setState(() {
      playing = true;
      warning = null;
    });
    try {
      if (cue.surah != 0) {
        reader ??= (await ref.read(mushafRepositoryProvider).reciters('hafs'))
            .firstWhere((r) => r.perVerse && r.riwaya == 'hafs' && r.style != 'muallim');
        if (!mounted || epoch != id) return;
        final player = audio ??= AudioPlayer();
        await player.stop();
        if (!mounted || epoch != id) return;
        await player.setUrl(reader!.verseUrl(cue.surah, cue.verse));
        if (!mounted || epoch != id) return;
        await player.setSpeed(0.82);
        if (!mounted || epoch != id) return;
        await player.play();
      } else {
        final t = voice ??= FlutterTts();
        if (await t.isLanguageAvailable('ar-SA') != true) throw StateError('Voix absente');
        await t.setLanguage('ar-SA');
        await t.setSpeechRate(0.35);
        await t.awaitSpeakCompletion(true);
        if (!mounted || epoch != id) return;
        final result = await t.speak(cue.words.replaceAll('·', '،'));
        if (result != 1 && epoch == id) throw StateError('Lecture impossible');
      }
    } on Object {
      if (mounted && epoch == id)
        setState(
          () => warning = l10n.guidedNoAudio,
        );
    } finally {
      if (mounted && epoch == id) setState(() => playing = false);
    }
  }

  Timer? delay;
  Completer<void>? waiting;
  void cancelWait() {
    delay?.cancel();
    final pending = waiting;
    if (pending != null && !pending.isCompleted) pending.complete();
    waiting = null;
  }

  int serial = 0;
  bool paused = false, finished = false, warmup = false;
  Future<void> _pause() async {
    serial++;
    cancelWait();
    setState(() => paused = true);
    await _stop();
  }

  Future<void> _run(int next) async {
    final ticket = ++serial;
    cancelWait();
    if (playing) await _stop();
    if (!mounted || ticket != serial) return;
    while (mounted && serial == ticket && next < steps.length) {
      final cue = steps[next];
      previous = index >= 0 && next == index + 1 ? steps[index].image : '';
      setState(() {
        index = next;
        paused = false;
        finished = false;
        warning = null;
      });
      final verse = cue.surah != 0;
      final words = verse ? texts['${cue.surah}:${cue.verse}']! : cue.words;
      final secs = (words.split(RegExp(r'\s+')).length * .54 + 2).clamp(4.0, 45.0);
      final minTime = _MovementState.clips.containsKey('$previous-${cue.image}') ? 5900 : 2000;
      final timer = Stopwatch()..start();
      final sound = mode != GuideMode.text;
      if (sound) {
        try {
          await _listen().timeout(const Duration(seconds: 80));
        } on TimeoutException {
          if (!mounted || serial != ticket) return;
          await _stop();
          if (!mounted || serial != ticket) return;
          setState(() => warning = l10n.guidedTextOnly);
        }
      }
      if (!mounted || serial != ticket) return;
      final duration = !sound || warning != null ? (secs * 1000).round() : timer.elapsedMilliseconds + 850;
      final wait = (duration < minTime ? minTime : duration) - timer.elapsedMilliseconds;
      if (wait > 0) {
        final done = Completer<void>();
        waiting = done;
        delay = Timer(Duration(milliseconds: wait), () => done.complete());
        await done.future;
      }
      if (!mounted || serial != ticket) return;
      next++;
    }
    if (mounted && serial == ticket) setState(() => finished = true);
  }

  void begin(String selected) {
    setState(() => name = selected);
    steps = lesson(cycles[selected]!);
    if (practice) {
      unawaited(_move(0));
      return;
    }
    if (warmup)
      steps.insert(0, const PrayerCue(0, 's8', CueStep.warmup, Formula.tashahhud));
    unawaited(_run(0));
  }

  Future<void> _exitScene() async {
    serial++;
    cancelWait();
    await _stop();
    if (mounted)
      setState(() {
        index = -1;
        warning = null;
        finished = false;
        paused = false;
      });
  }

  Widget _scene(PrayerCue cue, int count) {
    final verse = cue.surah != 0;
    final caption = verse ? texts['${cue.surah}:${cue.verse}']! : cue.words;
    const white = Colors.white;
    const gold = Color(0xffffd999);
    return Scaffold(
      backgroundColor: const Color(0xff17130f),
      body: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth > box.maxHeight * 1.22;
          final overlay = SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: l10n.guidedSettings,
                      color: white,
                      onPressed: _exitScene,
                      icon: const Icon(Icons.close),
                    ),
                    Expanded(
                      child: Text(
                        '${cycleLabel(context, name).split(" · ").first}   ·   '
                        '${cue.round == 0 ? l10n.guidedPrep : l10n.guidedRound(cue.round, count)}',
                        style: const TextStyle(color: white, fontWeight: FontWeight.w600, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      tooltip: mode == GuideMode.text ? l10n.guidedSoundOn : l10n.guidedSoundOff,
                      color: white,
                      onPressed: () {
                        mode = mode == GuideMode.text ? GuideMode.both : GuideMode.text;
                        unawaited(_run(index));
                      },
                      icon: Icon(mode == GuideMode.text ? Icons.volume_off : Icons.volume_up),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: LinearProgressIndicator(
                    value: (index + 1) / steps.length,
                    minHeight: 3,
                    backgroundColor: Colors.white24,
                    color: gold,
                  ),
                ),
                if (!wide) const Spacer(flex: 3),
                Flexible(
                  flex: wide ? 4 : 2,
                  fit: FlexFit.loose,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: SingleChildScrollView(
                      key: ValueKey(index),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            finished ? l10n.guidedDone : cue.title(l10n),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: gold, fontSize: 19, fontWeight: FontWeight.w600),
                          ),
                          if (!finished && (mode != GuideMode.voice || warning != null))
                            Text(
                              caption,
                              textAlign: TextAlign.center,
                              textDirection: TextDirection.rtl,
                              style: const TextStyle(
                                fontFamily: 'Amiri Quran',
                                color: white,
                                fontSize: 26,
                                height: 1.7,
                              ),
                            ),
                          if (warning != null) Text(warning!, style: const TextStyle(color: gold)),
                          if (verse && reader != null && mode != GuideMode.text)
                            Text(
                              '${reader!.name} · EveryAyah',
                              style: const TextStyle(color: Colors.white70, fontSize: 11),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (verse && !finished)
                  TextButton(
                    onPressed: () => _run(afterSurah(steps, index)),
                    child: Text(l10n.guidedSkipSurah, style: const TextStyle(color: gold)),
                  ),
                if (finished)
                  FilledButton(onPressed: _exitScene, child: Text(l10n.guidedFinish))
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: l10n.guidedPrevious,
                        color: white,
                        onPressed: index == 0 ? null : () => _run(index - 1),
                        icon: const Icon(Icons.skip_previous),
                      ),
                      IconButton(
                        tooltip: l10n.guidedReplay,
                        color: white,
                        onPressed: () => _run(index),
                        icon: const Icon(Icons.replay),
                      ),
                      IconButton.filled(
                        style: IconButton.styleFrom(backgroundColor: gold, foregroundColor: Colors.black),
                        iconSize: 34,
                        tooltip: paused ? l10n.guidedResume : l10n.guidedPause,
                        onPressed: () => paused ? _run(index) : _pause(),
                        icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                      ),
                      IconButton(
                        tooltip: l10n.guidedNext,
                        color: white,
                        onPressed: () => _run(index + 1),
                        icon: const Icon(Icons.skip_next),
                      ),
                    ],
                  ),
                const SizedBox(height: 6),
              ],
            ),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 0,
                top: wide ? 0 : box.maxHeight * .06,
                right: wide ? box.maxWidth * .39 : 0,
                bottom: wide ? 0 : box.maxHeight * .28,
                child: _Movement(
                  key: ValueKey(index),
                  current: cue.image,
                  previous: previous,
                  paused: paused,
                  immersive: true,
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: wide ? Alignment.centerLeft : Alignment.topCenter,
                    end: wide ? Alignment.centerRight : Alignment.bottomCenter,
                    stops: wide ? const [0, .49, .61, 1] : const [0, .13, .52, .72],
                    colors: wide
                        ? const [Colors.transparent, Colors.transparent, Color(0xff17130f), Color(0xff17130f)]
                        : const [Color(0xb3000000), Colors.transparent, Colors.transparent, Color(0xff17130f)],
                  ),
                ),
              ),
              Positioned.fill(left: wide ? box.maxWidth * .61 : 0, child: overlay),
            ],
          );
        },
      ),
    );
  }

  Future<void> _move(int next) async {
    if (next < 0 || next >= steps.length) return;
    if (playing) await _stop();
    if (!mounted) return;
    previous = index >= 0 && next == index + 1 ? steps[index].image : "";
    setState(() {
      index = next;
      warning = null;
    });
    if (mode != GuideMode.text) await _listen();
  }

  Future<void> _choose(CueStep choice) async {
    final next = steps[index + 1];
    if (choice == next.step) {
      await _move(index + 1);
      return;
    }
    final fix = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.guidedFixTitle),
        content: Text(
          '${l10n.guidedFixBody(steps[index].title(l10n), choice.label(l10n), next.title(l10n))}'
          '${next.step == CueStep.sitLast ? ' ${l10n.guidedFixLast(cycles[name]!)}' : ''}',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l10n.retry)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(l10n.guidedFix)),
        ],
      ),
    );
    if (!mounted || fix != true) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(next.title(l10n)),
        content: SizedBox(height: 220, width: 230, child: Guide3dFrameView(frame: Guide3dFrame(next.image))),
        actions: <Widget>[FilledButton(onPressed: () => Navigator.pop(c), child: Text(l10n.guidedMyTurn))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topic = learnTopic(learnLang(context), LearnIds.salat)!;
    final count = cycles[name]!;
    final cue = index < 0 ? null : steps[index];
    if (cue != null && !practice) return _scene(cue, count);
    final last = index == steps.length - 1;
    final quiz = cue != null && practice && !last && steps[index + 1].image != cue.image;
    final options = quiz
        ? (<CueStep>{
            steps[index + 1].step,
            CueStep.stand,
            CueStep.bow,
            CueStep.sitLast,
            CueStep.prostrate2,
          }.take(3).toList()..sort((a, b) => a.label(l10n).compareTo(b.label(l10n))))
        : <CueStep>[];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.guidedTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: ListView(
              key: ValueKey<int>(index),
              padding: const EdgeInsets.all(18),
              children: <Widget>[
                if (cue == null) ...<Widget>[
                  Text(
                    practice ? l10n.guidedWhich : l10n.guidedTouch,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: <Widget>[
                      for (final e in cycles.entries)
                        ChoiceChip(
                          label: Text('${cycleLabel(context, e.key)} · ${e.value}'),
                          selected: name == e.key,
                          onSelected: (_) {
                            if (!loading && texts.length == 11 && !practice) {
                              begin(e.key);
                            } else {
                              setState(() => name = e.key);
                            }
                          },
                        ),
                    ],
                  ),
                  Text(topic.sections[2].steps[cycles.keys.toList().indexOf(name)].text),
                  const Divider(height: 32),
                  Wrap(
                    spacing: 6,
                    children: <Widget>[
                      for (final (m, label) in <(GuideMode, String)>[
                        (GuideMode.text, l10n.guidedText),
                        (GuideMode.voice, l10n.guidedVoice),
                        (GuideMode.both, l10n.guidedBoth),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: mode == m,
                          onSelected: (_) => setState(() => mode = m),
                        ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.guidedPractice),
                    subtitle: Text(l10n.guidedPracticeHint),
                    value: practice,
                    onChanged: (v) => setState(() => practice = v),
                  ),
                  if (!practice)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: warmup,
                      title: Text(l10n.guidedWarmup),
                      subtitle: Text(l10n.guidedWarmupHint),
                      onChanged: (v) => setState(() => warmup = v),
                    ),
                  const SizedBox(height: 12),
                  Text(topic.intro),
                  const SizedBox(height: 8),
                  Text(l10n.guidedIntention(cycleLabel(context, name))),
                  if (mode != GuideMode.text)
                    OutlinedButton(
                      onPressed: _prepare,
                      child: Text(playing ? l10n.guidedStop : l10n.guidedHearIntro),
                    ),
                  const SizedBox(height: 12),
                  Text(l10n.guidedNote),
                  const SizedBox(height: 8),
                  Text(l10n.guidedSources),
                  const SizedBox(height: 12),
                  if (warning != null) Text(warning!),
                  if (loading)
                    const LinearProgressIndicator()
                  else if (texts.length != 11)
                    OutlinedButton(onPressed: _load, child: Text(l10n.retry))
                  else
                    FilledButton(onPressed: () => begin(name), child: Text(l10n.guidedStart)),
                ] else ...<Widget>[
                  Text('${cycleLabel(context, name)} · ${l10n.guidedRound(cue.round, count)}', textAlign: TextAlign.center),
                  LinearProgressIndicator(value: (index + 1) / steps.length),
                  Container(
                    height: 240,
                    color: const Color(0xff0c2331),
                    child: _Movement(key: ValueKey<int>(index), current: cue.image, previous: previous),
                  ),
                  Text(cue.title(l10n), style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
                  if (mode != GuideMode.voice || warning != null)
                    Text(
                      cue.surah == 0 ? cue.words : texts['${cue.surah}:${cue.verse}']!,
                      textDirection: TextDirection.rtl,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontFamily: 'Amiri Quran', fontSize: 27, height: 1.9),
                    ),
                  if (warning != null) Text(warning!),
                  if (cue.surah != 0 && reader != null && mode != GuideMode.text) Text('${reader!.name} · EveryAyah.com'),
                  if (mode != GuideMode.text)
                    OutlinedButton(onPressed: _listen, child: Text(playing ? l10n.guidedStop : l10n.guidedReplayAudio)),
                  if (last)
                    FilledButton(
                      onPressed: () async {
                        await _stop();
                        if (mounted)
                          setState(() {
                            index = -1;
                            warning = null;
                          });
                      },
                      child: Text(l10n.guidedEnd),
                    )
                  else if (quiz) ...<Widget>[
                    Text(l10n.guidedQuiz),
                    for (final option in options)
                      OutlinedButton(onPressed: playing ? null : () => _choose(option), child: Text(option.label(l10n))),
                  ] else
                    FilledButton(
                      onPressed: playing ? null : () => _move(index + 1),
                      child: Text(l10n.guidedContinue),
                    ),
                  TextButton(
                    onPressed: () async {
                      if (index > 0) {
                        await _move(index - 1);
                      } else {
                        await _stop();
                        if (mounted) setState(() => index = -1);
                      }
                    },
                    child: Text(index > 0 ? l10n.guidedStepBack : l10n.guidedSettings),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Movement extends StatefulWidget {
  const _Movement({
    super.key,
    required this.current,
    required this.previous,
    this.paused = false,
    this.immersive = false,
  });
  final bool paused, immersive;
  final String current, previous;
  @override
  State<_Movement> createState() => _MovementState();
}

class _MovementState extends State<_Movement> {
  VideoPlayerController? controller;
  bool started = false;
  static const frames = <String, String>{
    's1': '01-ouverture',
    's2': '02-debout',
    's3': '03-inclinaison',
    's4': '02-debout',
    's5': '04-prosternation',
    's6': '05-assise',
    's8': '05-assise',
  };
  static const clips = <String, String>{
    's1-s2': 'ouverture',
    's2-s3': 'inclinaison',
    's3-s4': 'redressement',
    's4-s5': 'descente',
    's5-s6': 'assise',
    's6-s5': 'retour',
    's5-s8': 'assise',
  };
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (started || MediaQuery.disableAnimationsOf(context)) return;
    started = true;
    final name = clips['${widget.previous}-${widget.current}'];
    if (name != null) unawaited(start(name));
  }

  Future<void> start(String name) async {
    final player = VideoPlayerController.asset(
      'assets/nafar/$name.mp4',
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    controller = player;
    try {
      await player.initialize();
      if (!mounted) return;
      await player.setVolume(0);
      if (!mounted) return;
      if (!widget.paused) await player.play();
      if (mounted) setState(() {});
    } on Object {
      if (mounted) {
        setState(() => controller = null);
        await player.dispose();
      }
    }
  }

  @override
  void didUpdateWidget(_Movement oldWidget) {
    super.didUpdateWidget(oldWidget);
    final video = controller;
    if (video != null && video.value.isInitialized && oldWidget.paused != widget.paused) {
      unawaited(widget.paused ? video.pause() : video.play());
    }
  }

  @override
  void dispose() {
    unawaited(controller?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = frames[widget.current];
    final player = controller;
    final fallback = Guide3dFrameView(frame: Guide3dFrame(widget.current));
    if (frame == null) return fallback;
    Widget stage(Widget media, double aspect) {
      if (!widget.immersive)
        return Center(
          child: AspectRatio(aspectRatio: aspect, child: media),
        );
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/nafar/$frame.webp', fit: BoxFit.cover),
          const ColoredBox(color: Color(0xc2130e09)),
          LayoutBuilder(
            builder: (_, b) {
              final ratio = b.maxWidth / b.maxHeight;
              final scale = ratio < .84 ? .84 : ratio;
              return ClipRect(
                child: OverflowBox(
                  maxWidth: b.maxHeight * scale,
                  minWidth: 0,
                  child: SizedBox(width: b.maxHeight * scale, height: b.maxHeight, child: media),
                ),
              );
            },
          ),
        ],
      );
    }

    final photo = stage(
      Image.asset('assets/nafar/$frame.webp', fit: BoxFit.contain, errorBuilder: (_, error, trace) => fallback),
      .75,
    );
    if (player == null || !player.value.isInitialized || MediaQuery.disableAnimationsOf(context)) return photo;
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (context, value, child) {
        if (value.hasError || value.isCompleted) return photo;
        return stage(
          FittedBox(
            fit: widget.immersive ? BoxFit.cover : BoxFit.contain,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(width: value.size.width, height: value.size.height, child: VideoPlayer(player)),
          ),
          value.aspectRatio,
        );
      },
    );
  }
}
