import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/prefs/app_prefs.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../watch/presentation/watch_widgets.dart';
import '../application/mushaf_controllers.dart';
import '../application/reading_mode.dart';
import 'reading_mode_sheet.dart';

/// The Quran: the 114 surahs of the chosen reading (Hafs or Warsh, never mixed), each read and
/// listened to with a great reciter.
class MushafScreen extends ConsumerStatefulWidget {
  const MushafScreen({super.key});

  @override
  ConsumerState<MushafScreen> createState() => _MushafScreenState();
}

class _MushafScreenState extends ConsumerState<MushafScreen> {
  late String _riwaya = ref.read(appPrefsProvider).riwaya ?? 'hafs';
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    // When the Quran opens, ask how to read it (unless the person said not to ask again).
    ref.read(readingModeProvider.notifier).loaded.then((_) {
      if (mounted && ref.read(readingModeProvider).askEachTime) showReadingModeSheet(context);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(Surah s, String q) {
    if (q.isEmpty) return true;
    final n = q.toLowerCase().replaceAll('-', ' ');
    return s.number.toString() == q || s.nameTranslit.toLowerCase().replaceAll('-', ' ').contains(n) ||
        s.nameAr.contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surahs = ref.watch(mushafSurahsProvider(_riwaya));
    final q = _search.text.trim();
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mushafTitle), actions: const <Widget>[ReadingModeButton()]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          const _OpenBookCard(),
          const SizedBox(height: NafarSpacing.md),
          _SmallCard(
            key: const Key('mushaf-memorize'),
            icon: Icons.mic_none,
            title: l10n.lessonHomeTitle,
            hint: l10n.lessonHomeHint,
            onTap: () => context.push(Routes.memorize),
          ),
          const SizedBox(height: NafarSpacing.md),
          Row(children: <Widget>[
            Expanded(
              child: _SmallCard(
                key: const Key('mushaf-progress'),
                icon: Icons.insights_outlined,
                title: l10n.progressTitle,
                hint: l10n.progressCardHint,
                onTap: () => context.push(Routes.quranProgress),
              ),
            ),
            const SizedBox(width: NafarSpacing.md),
            Expanded(
              child: _SmallCard(
                key: const Key('mushaf-offline'),
                icon: Icons.download_for_offline_outlined,
                title: l10n.offlineTitle,
                hint: l10n.offlineCardHint,
                onTap: () => context.push(Routes.offline),
              ),
            ),
          ]),
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.mushafIntro, style: const TextStyle(color: NafarColors.textMuted)),
          const SizedBox(height: NafarSpacing.md),
          SegmentedButton<String>(
            key: const Key('mushaf-riwaya'),
            segments: const <ButtonSegment<String>>[
              ButtonSegment<String>(value: 'hafs', label: Text('Hafs')),
              ButtonSegment<String>(value: 'warsh', label: Text('Warsh')),
            ],
            selected: <String>{_riwaya},
            onSelectionChanged: (v) => setState(() => _riwaya = v.first),
          ),
          const SizedBox(height: NafarSpacing.md),
          TextField(
            key: const Key('mushaf-search'),
            controller: _search,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.mushafSearch),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: NafarSpacing.sm),
          surahs.when(
            data: (all) => Column(children: <Widget>[
              for (final s in all.where((s) => _matches(s, q)))
                ListTile(
                  key: Key('mushaf-surah-${s.number}'),
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: NafarColors.primary.withValues(alpha: 0.08),
                    child: Text('${s.number}', style: const TextStyle(color: NafarColors.primary)),
                  ),
                  title: Text(s.nameTranslit),
                  subtitle: Text(l10n.mushafVerses(s.ayahs)),
                  trailing: Text(s.nameAr,
                      textDirection: TextDirection.rtl,
                      style: const TextStyle(
                          fontFamily: NafarTypography.quranFamily,
                          fontFamilyFallback: NafarTypography.quranFallback,
                          fontSize: 20)),
                  onTap: () => context.push(Routes.mushafSurah(s.number, _riwaya)),
                ),
            ]),
            loading: () => const Padding(
                padding: EdgeInsets.all(NafarSpacing.xl), child: Center(child: CircularProgressIndicator())),
            error: (e, _) => WatchErrorText(e),
          ),
        ],
      ),
    );
  }
}

/// The way into the 3D book.
class _OpenBookCard extends StatelessWidget {
  const _OpenBookCard();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Material(
      color: NafarBrand.navy,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(NafarRadius.card),
      child: InkWell(
        key: const Key('mushaf-open-book'),
        onTap: () => context.push(Routes.quranBook),
        child: Stack(children: <Widget>[
          Positioned.fill(child: Image.asset('assets/images/quran-night.webp', fit: BoxFit.cover)),
          Padding(
            padding: const EdgeInsets.all(NafarSpacing.lg),
            child: Row(children: <Widget>[
              Container(
                width: 66,
                height: 88,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(5), right: Radius.circular(2)),
                  boxShadow: <BoxShadow>[BoxShadow(color: NafarBrand.gold.withValues(alpha: 0.45), blurRadius: 18)],
                  image: const DecorationImage(image: AssetImage('assets/images/quran-cover.webp'), fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: NafarSpacing.lg),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(l10n.bookOpenHero,
                      style: const TextStyle(color: NafarBrand.ivory, fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: NafarSpacing.xs),
                  Text(l10n.bookOpenHeroHint,
                      style: TextStyle(color: NafarBrand.ivory.withValues(alpha: 0.8), fontSize: 13)),
                ]),
              ),
              const Icon(Icons.chevron_right, color: NafarBrand.goldLight),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _SmallCard extends StatelessWidget {
  const _SmallCard({super.key, required this.icon, required this.title, required this.hint, required this.onTap});

  final IconData icon;
  final String title;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: NafarColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(NafarRadius.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(NafarRadius.card),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(NafarSpacing.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Icon(icon, color: NafarColors.primary),
              const SizedBox(height: NafarSpacing.xs),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(hint, style: const TextStyle(color: NafarColors.textMuted, fontSize: 12.5)),
            ]),
          ),
        ),
      );
}
