import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../mushaf/application/mushaf_controllers.dart';
import '../../quran_progress/application/progress_controller.dart';
import '../../watch/presentation/watch_widgets.dart' show WatchErrorText;

/// "Apprendre une sourate": choose what to learn. Short surahs first, then all of them.
class MemorizeScreen extends ConsumerStatefulWidget {
  const MemorizeScreen({super.key});

  /// The usual first surahs of a learner.
  static const first = <int>[1, 112, 113, 114, 108, 103, 110, 111];

  @override
  ConsumerState<MemorizeScreen> createState() => _MemorizeScreenState();
}

class _MemorizeScreenState extends ConsumerState<MemorizeScreen> {
  String _query = '';

  bool _matches(Surah s) {
    if (_query.isEmpty) return true;
    String plain(String t) => t.toLowerCase().replaceAll(RegExp("[-' ]"), '');
    return '${s.number}' == _query || plain(s.nameTranslit).contains(plain(_query)) || s.nameAr.contains(_query);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surahs = ref.watch(mushafSurahsProvider('hafs'));
    ref.watch(progressProvider);
    final known = ref.read(progressProvider.notifier).bySurah;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.lessonHomeTitle)),
      body: surahs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: WatchErrorText(e)),
        data: (all) => ListView(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.xxxl),
          children: <Widget>[
            const _Intro(),
            const SizedBox(height: NafarSpacing.section),
            Text(l10n.lessonStartWith, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: NafarSpacing.md),
            Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.sm, children: <Widget>[
              for (final n in MemorizeScreen.first)
                if (n <= all.length)
                  ActionChip(
                    key: Key('lesson-first-$n'),
                    label: Text(all[n - 1].nameTranslit),
                    onPressed: () => context.push(Routes.lesson(n)),
                  ),
            ]),
            const SizedBox(height: NafarSpacing.section),
            Text(l10n.lessonAllSurahs, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: NafarSpacing.md),
            TextField(
              key: const Key('lesson-search'),
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.mushafSearch),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
            const SizedBox(height: NafarSpacing.sm),
            for (final s in all.where(_matches))
              ListTile(
                key: Key('lesson-surah-${s.number}'),
                contentPadding: EdgeInsets.zero,
                leading: _Ring(number: s.number, share: (known[s.number]?.learned ?? 0) / s.ayahs),
                title: Text(s.nameTranslit),
                subtitle: Text(l10n.mushafVerses(s.ayahs)),
                trailing: Text(s.nameAr,
                    textDirection: TextDirection.rtl,
                    style: const TextStyle(
                        fontFamily: NafarTypography.quranFamily,
                        fontFamilyFallback: NafarTypography.quranFallback,
                        fontSize: 20)),
                onTap: () => context.push(Routes.lesson(s.number)),
              ),
          ],
        ),
      ),
    );
  }
}

/// The number of the surah, circled in gold as far as it is known by heart.
class _Ring extends StatelessWidget {
  const _Ring({required this.number, required this.share});

  final int number;
  final double share;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 42,
        child: Stack(alignment: Alignment.center, children: <Widget>[
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: share.clamp(0, 1),
              strokeWidth: 2.5,
              color: NafarBrand.gold,
              backgroundColor: NafarColors.primary.withValues(alpha: 0.10),
            ),
          ),
          Text('$number', style: const TextStyle(color: NafarColors.primary, fontWeight: FontWeight.w600)),
        ]),
      );
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget step(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: NafarSpacing.md),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Icon(icon, size: 20, color: NafarBrand.goldLight),
            const SizedBox(width: NafarSpacing.md),
            Expanded(child: Text(text, style: const TextStyle(color: NafarBrand.ivory, height: 1.35))),
          ]),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(NafarRadius.card),
      child: ColoredBox(
        color: NafarBrand.navy,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Image.asset('assets/images/lesson-daara.webp', fit: BoxFit.cover, alignment: const Alignment(0, 0.6),
                excludeFromSemantics: true),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(NafarSpacing.lg, NafarSpacing.xs, NafarSpacing.lg, NafarSpacing.lg),
            child: Column(children: <Widget>[
              step(Icons.headphones_outlined, l10n.lessonStep1),
              step(Icons.touch_app_outlined, l10n.lessonStep2),
              step(Icons.mic_none, l10n.lessonStep3),
            ]),
          ),
        ]),
      ),
    );
  }
}
