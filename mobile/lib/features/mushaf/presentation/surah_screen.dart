import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../watch/presentation/verse_panel.dart' show verseMark;
import '../../watch/presentation/watch_widgets.dart';
import '../../offline/application/downloads_controller.dart';
import '../../offline/presentation/downloads_screen.dart' show SurahDownloadButton;
import '../../quran_progress/application/progress_controller.dart';
import '../../quran_progress/presentation/progress_screen.dart' show MemoButtons;
import '../application/book_controllers.dart';
import '../application/mushaf_controllers.dart';
import '../application/reading_mode.dart';
import 'reading_mode_sheet.dart';

/// One surah: the verified text (Hafs) with its meaning, and a human reciter. With a per-verse
/// reciter the verse being recited is highlighted, and a tap on a verse plays from there.
/// Warsh: no verified Warsh text yet, and Hafs text is never shown instead: the surah is listened to.
class SurahScreen extends ConsumerWidget {
  const SurahScreen({super.key, required this.surah, required this.riwaya});

  final int surah;
  final String riwaya;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final surahs = ref.watch(mushafSurahsProvider(riwaya));
    return surahs.when(
      data: (all) => _SurahBody(meta: all[surah - 1], riwaya: riwaya),
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(appBar: AppBar(), body: Center(child: WatchErrorText(e))),
    );
  }
}

class _SurahBody extends ConsumerWidget {
  const _SurahBody({required this.meta, required this.riwaya});

  final Surah meta;
  final String riwaya;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final reciters = ref.watch(mushafRecitersProvider(riwaya));
    final key = (surah: meta.number, verses: meta.ayahs);
    final player = ref.watch(surahPlayerProvider(key));
    final lowData = ref.watch(lowDataProvider);
    final list = reciters.valueOrNull ?? const <Reciter>[];
    final chosenId = ref.watch(chosenReciterProvider(riwaya));
    final reciter = list.where((r) => r.id == chosenId).firstOrNull ?? list.firstOrNull;
    final ctrl = ref.read(surahPlayerProvider(key).notifier);
    // A downloaded surah plays from the phone (made ready before any tap, for the browser).
    if (reciter != null) ref.watch(surahPreparedProvider((surah: meta.number, reciterId: reciter.id)));
    // The verse being heard is where to resume.
    ref.listen<int?>(surahPlayerProvider(key).select((p) => p.verse), (_, v) {
      if (v != null) ref.read(progressProvider.notifier).readVerse((surah: meta.number, verse: v));
    });
    return Scaffold(
      appBar: AppBar(
        title: Text('${meta.number}. ${meta.nameTranslit}'),
        actions: <Widget>[
          if (riwaya == 'hafs') const ReadingModeButton(),
          if (reciter != null) SurahDownloadButton(surah: meta, reciter: reciter),
          if (riwaya == 'hafs')
            IconButton(
              key: const Key('mushaf-learn-surah'),
              tooltip: l10n.lessonHomeTitle,
              icon: const Icon(Icons.mic_none),
              onPressed: () {
                ctrl.stop();
                context.push(Routes.lesson(meta.number));
              },
            ),
          if (riwaya == 'hafs')
            IconButton(
              key: const Key('mushaf-see-in-book'),
              tooltip: l10n.bookSeeInBook,
              icon: const Icon(Icons.auto_stories_outlined),
              onPressed: () async {
                final index = await ref.read(mushafIndexProvider.future);
                if (context.mounted) {
                  await context.push(Routes.quranBookAt(index.pageOf((surah: meta.number, verse: 1))));
                }
              },
            ),
          Padding(
            padding: const EdgeInsets.only(right: NafarSpacing.gutter),
            child: Center(child: Text(meta.nameAr, textDirection: TextDirection.rtl, style: const TextStyle(
                fontFamily: NafarTypography.quranFamily, fontFamilyFallback: NafarTypography.quranFallback,
                fontSize: 22))),
          ),
        ],
      ),
      bottomNavigationBar: reciter == null
          ? null
          : _PlayerBar(
              reciter: reciter,
              reciters: list,
              state: player,
              lowData: lowData,
              onToggle: () => ctrl.toggle(reciter, lowData: lowData),
              onReciter: (r) {
                ref.read(chosenReciterProvider(riwaya).notifier).state = r.id;
                ctrl.restart(r, lowData: lowData);
              },
              onLowData: (v) {
                ref.read(lowDataProvider.notifier).state = v;
                ctrl.restart(reciter, lowData: v);
              },
            ),
      body: reciters.hasError
          ? Center(child: WatchErrorText(reciters.error!))
          : riwaya == 'hafs'
              ? _HafsText(meta: meta, lang: lang, player: player,
                  onVerse: reciter == null || !reciter.perVerse
                      ? null
                      : (v) => ctrl.playFrom(reciter, verse: v, lowData: lowData))
              : ListView(padding: const EdgeInsets.all(NafarSpacing.gutter), children: <Widget>[
                  Container(
                    key: const Key('mushaf-warsh-note'),
                    padding: const EdgeInsets.all(NafarSpacing.lg),
                    decoration: BoxDecoration(
                      color: NafarColors.primary.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(NafarRadius.card),
                    ),
                    child: Row(children: <Widget>[
                      const Icon(Icons.headphones_outlined, color: NafarColors.primary),
                      const SizedBox(width: NafarSpacing.md),
                      Expanded(child: Text(l10n.mushafWarshNote(meta.ayahs))),
                    ]),
                  ),
                ]),
    );
  }
}

class _HafsText extends ConsumerWidget {
  const _HafsText({required this.meta, required this.lang, required this.player, required this.onVerse});

  final Surah meta;
  final String lang;
  final SurahPlayerState player;
  final void Function(int verse)? onVerse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final mode = ref.watch(readingModeProvider.select((p) => p.mode));
    // Arabic readers get no translation by default; asking for one shows the French.
    final textLang = mode.showsMeaning && lang == 'ar' ? 'fr' : lang;
    final text = ref.watch(surahTextProvider((surah: meta.number, verses: meta.ayahs, lang: textLang)));
    final memo = ref.watch(progressProvider.select((p) => p.memo));
    return text.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: WatchErrorText(e)),
      data: (p) => ListView.builder(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
        itemCount: p.verses.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return meta.number == 1 || meta.number == 9 || !mode.showsArabic
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: NafarSpacing.lg),
                    child: Text('بِسْمِ ٱللَّهِ ٱلرَّحْمَـٰنِ ٱلرَّحِيمِ',
                        key: const Key('mushaf-basmala'),
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.rtl,
                        style: NafarTypography.quranVerse.copyWith(
                            color: player.basmala ? NafarColors.primary : null)),
                  );
          }
          if (i == p.verses.length + 1) {
            return Padding(
              padding: const EdgeInsets.only(top: NafarSpacing.lg),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(l10n.versesSource(p.source), style: Theme.of(context).textTheme.bodySmall),
                if (mode.showsPhonetic)
                  Text(l10n.readingModePhoneticNote, style: Theme.of(context).textTheme.bodySmall),
              ]),
            );
          }
          final v = p.verses[i - 1];
          final current = player.verse == v.number;
          return InkWell(
            key: Key('mushaf-verse-${v.number}'),
            borderRadius: BorderRadius.circular(NafarRadius.card),
            onTap: onVerse == null ? null : () => onVerse!(v.number),
            onLongPress: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => Padding(
                padding: const EdgeInsets.all(NafarSpacing.lg),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                  Text(l10n.bookVerseRef(meta.nameTranslit, v.number), style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: NafarSpacing.md),
                  MemoButtons(verse: (surah: meta.number, verse: v.number)),
                ]),
              ),
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.all(NafarSpacing.md),
              margin: const EdgeInsets.only(bottom: NafarSpacing.sm),
              decoration: BoxDecoration(
                color: current ? NafarColors.primary.withValues(alpha: 0.08) : null,
                borderRadius: BorderRadius.circular(NafarRadius.card),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                if (memo.containsKey('${meta.number}:${v.number}'))
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Icon(memo['${meta.number}:${v.number}']!.learned ? Icons.verified : Icons.psychology_alt_outlined,
                        key: Key('mushaf-memo-${v.number}'), size: 18, color: NafarBrand.gold),
                  ),
                if (mode.showsArabic)
                  Text('${v.text} ${verseMark(v.number)}',
                      key: Key('mushaf-arabic-${v.number}'),
                      textDirection: TextDirection.rtl, style: NafarTypography.quranVerse),
                if (mode.showsPhonetic && v.transliteration != null) ...<Widget>[
                  if (mode.showsArabic) const SizedBox(height: NafarSpacing.xs),
                  Text(mode.showsArabic ? v.transliteration! : '${v.number}. ${v.transliteration}',
                      key: Key('mushaf-phonetic-${v.number}'),
                      style: TextStyle(
                          fontStyle: FontStyle.italic,
                          fontSize: mode.showsArabic ? 15 : 18,
                          height: 1.5,
                          color: mode.showsArabic ? NafarColors.primary : null)),
                ],
                if (mode.showsMeaning && v.translation != null) ...<Widget>[
                  if (mode != QuranReadingMode.meaning) const SizedBox(height: NafarSpacing.xs),
                  Text('${v.number}. ${v.translation}',
                      key: Key('mushaf-meaning-${v.number}'),
                      style: mode == QuranReadingMode.meaning
                          ? const TextStyle(fontSize: 17, height: 1.55)
                          : const TextStyle(color: NafarColors.textMuted)),
                ],
              ]),
            ),
          );
        },
      ),
    );
  }
}

class _PlayerBar extends StatelessWidget {
  const _PlayerBar({
    required this.reciter,
    required this.reciters,
    required this.state,
    required this.lowData,
    required this.onToggle,
    required this.onReciter,
    required this.onLowData,
  });

  final Reciter reciter;
  final List<Reciter> reciters;
  final SurahPlayerState state;
  final bool lowData;
  final VoidCallback onToggle;
  final ValueChanged<Reciter> onReciter;
  final ValueChanged<bool> onLowData;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      child: Material(
        elevation: 8,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.sm, NafarSpacing.sm),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            if (state.error != null)
              Text(l10n.mushafAudioError, key: const Key('mushaf-audio-error'),
                  style: const TextStyle(color: NafarColors.danger)),
            Row(children: <Widget>[
              IconButton.filled(
                key: const Key('mushaf-play'),
                tooltip: state.playing ? l10n.mushafPause : l10n.mushafPlay,
                icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
                onPressed: onToggle,
              ),
              const SizedBox(width: NafarSpacing.sm),
              Expanded(
                child: PopupMenuButton<Reciter>(
                  key: const Key('mushaf-reciter'),
                  tooltip: l10n.mushafReciter,
                  onSelected: onReciter,
                  itemBuilder: (_) => <PopupMenuEntry<Reciter>>[
                    for (final r in reciters)
                      CheckedPopupMenuItem<Reciter>(value: r, checked: r.id == reciter.id, child: Text(r.name)),
                  ],
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                    Row(children: <Widget>[
                      Flexible(child: Text(reciter.name, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                      const Icon(Icons.arrow_drop_down),
                    ]),
                    Text(l10n.mushafCredit(reciter.source),
                        style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                  ]),
                ),
              ),
              if (reciter.lowDataUrl != null)
                IconButton(
                  key: const Key('mushaf-low-data'),
                  tooltip: l10n.mushafLowData,
                  isSelected: lowData,
                  icon: const Icon(Icons.data_saver_off),
                  selectedIcon: const Icon(Icons.data_saver_on),
                  onPressed: () => onLowData(!lowData),
                ),
            ]),
          ]),
        ),
      ),
    );
  }
}
