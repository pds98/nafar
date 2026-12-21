import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../mushaf/application/book_controllers.dart';
import '../../mushaf/application/mushaf_controllers.dart';
import '../application/progress_controller.dart';

/// My Quran progress: where I stopped, today's pages and goal, days in a row, verses learned by
/// heart and those to review today. Kept on this phone only.
class ProgressScreen extends ConsumerWidget {
  const ProgressScreen({super.key});

  static const goals = <int>[0, 1, 2, 5, 10, 20];

  Future<void> _openAt(BuildContext context, WidgetRef ref, VerseRef v) async {
    final index = await ref.read(mushafIndexProvider.future);
    if (context.mounted) await context.push(Routes.quranBookAt(index.pageOf(v)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = ref.watch(progressProvider);
    final ctrl = ref.read(progressProvider.notifier);
    final surahs = ref.watch(mushafSurahsProvider('hafs')).valueOrNull ?? const <Surah>[];
    String name(int s) => s >= 1 && s <= surahs.length ? surahs[s - 1].nameTranslit : '$s';
    final today = ctrl.pagesToday;
    final due = ctrl.dueToday;
    final bySurah = ctrl.bySurah.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.progressTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          // Resume.
          Card(
            color: NafarBrand.navy,
            child: ListTile(
              key: const Key('progress-resume'),
              contentPadding: const EdgeInsets.symmetric(horizontal: NafarSpacing.lg, vertical: NafarSpacing.sm),
              leading: const Icon(Icons.bookmark, color: NafarBrand.gold, size: 32),
              title: Text(l10n.progressResume,
                  style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700)),
              subtitle: Text(
                  p.last == null || p.lastPage == null
                      ? l10n.progressNoneYet
                      : l10n.progressResumeAt(p.lastPage!, name(p.last!.surah), p.last!.verse),
                  style: TextStyle(color: NafarBrand.ivory.withValues(alpha: 0.8))),
              trailing: const Icon(Icons.chevron_right, color: NafarBrand.goldLight),
              onTap: () => context.push(p.lastPage == null ? Routes.quranBook : Routes.quranBookAt(p.lastPage!)),
            ),
          ),
          const SizedBox(height: NafarSpacing.lg),
          // Today.
          Row(children: <Widget>[
            SizedBox(
              width: 76,
              height: 76,
              child: Stack(fit: StackFit.expand, children: <Widget>[
                CircularProgressIndicator(
                  key: const Key('progress-goal-ring'),
                  value: p.dailyGoal == 0 ? (today > 0 ? 1 : 0) : (today / p.dailyGoal).clamp(0.0, 1.0),
                  strokeWidth: 7,
                  backgroundColor: NafarColors.primary.withValues(alpha: 0.1),
                ),
                Center(child: Text('$today', style: theme.textTheme.headlineSmall)),
              ]),
            ),
            const SizedBox(width: NafarSpacing.lg),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(
                    p.dailyGoal == 0 ? l10n.progressPagesToday(today) : l10n.progressGoalDone(today, p.dailyGoal),
                    key: const Key('progress-today'),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Row(children: <Widget>[
                  const Icon(Icons.local_fire_department, size: 18, color: NafarBrand.gold),
                  const SizedBox(width: 4),
                  Text(l10n.progressStreak(ctrl.streak), key: const Key('progress-streak')),
                ]),
              ]),
            ),
          ]),
          const SizedBox(height: NafarSpacing.md),
          Text(l10n.progressGoal, style: theme.textTheme.titleSmall),
          const SizedBox(height: NafarSpacing.xs),
          Wrap(spacing: NafarSpacing.sm, children: <Widget>[
            for (final g in goals)
              ChoiceChip(
                key: Key('progress-goal-$g'),
                label: Text(g == 0 ? l10n.progressNoGoal : l10n.progressPagesShort(g)),
                selected: p.dailyGoal == g,
                onSelected: (_) => ctrl.setGoal(g),
              ),
          ]),
          const Divider(height: NafarSpacing.xxl),
          // Learning by heart.
          Text(l10n.progressMemo, style: theme.textTheme.titleLarge),
          const SizedBox(height: NafarSpacing.xs),
          Text('${l10n.progressLearnedCount(ctrl.learnedCount)} · ${l10n.progressLearningCount(ctrl.learningCount)}',
              key: const Key('progress-memo-count'), style: const TextStyle(color: NafarColors.textMuted)),
          const SizedBox(height: NafarSpacing.md),
          if (p.memo.isEmpty)
            Text(l10n.progressEmptyMemo, key: const Key('progress-memo-empty'))
          else ...<Widget>[
            Text(l10n.progressReviewToday, style: theme.textTheme.titleSmall),
            const SizedBox(height: NafarSpacing.xs),
            if (due.isEmpty)
              Text(l10n.progressNoReview, key: const Key('progress-no-review'),
                  style: const TextStyle(color: NafarColors.textMuted))
            else
              for (final v in due.take(30))
                Card(
                  key: Key('progress-review-${v.surah}-${v.verse}'),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(NafarSpacing.lg, NafarSpacing.sm, NafarSpacing.sm, NafarSpacing.sm),
                    child: Row(children: <Widget>[
                      Expanded(
                        child: InkWell(
                          onTap: () => _openAt(context, ref, v),
                          child: Text(l10n.bookVerseRef(name(v.surah), v.verse),
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                      ),
                      TextButton(
                        key: Key('progress-again-${v.surah}-${v.verse}'),
                        onPressed: () => ctrl.reviewed(v, remembered: false),
                        child: Text(l10n.progressAgain),
                      ),
                      FilledButton.tonal(
                        key: Key('progress-remembered-${v.surah}-${v.verse}'),
                        onPressed: () => ctrl.reviewed(v, remembered: true),
                        child: Text(l10n.progressRemembered),
                      ),
                    ]),
                  ),
                ),
            const SizedBox(height: NafarSpacing.lg),
            Text(l10n.progressBySurah, style: theme.textTheme.titleSmall),
            for (final e in bySurah)
              ListTile(
                key: Key('progress-surah-${e.key}'),
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: NafarColors.primary.withValues(alpha: 0.08),
                  child: Text('${e.key}', style: const TextStyle(color: NafarColors.primary)),
                ),
                title: Text(name(e.key)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: e.key <= surahs.length ? e.value.learned / surahs[e.key - 1].ayahs : null,
                    backgroundColor: NafarColors.primary.withValues(alpha: 0.1),
                  ),
                  const SizedBox(height: 4),
                  Text(l10n.progressSurahLine(e.value.learned, e.value.learning,
                      e.key <= surahs.length ? surahs[e.key - 1].ayahs : '…')),
                ]),
                onTap: () => context.push(Routes.mushafSurah(e.key, 'hafs')),
              ),
          ],
          const SizedBox(height: NafarSpacing.xl),
          Row(children: <Widget>[
            const Icon(Icons.lock_outline, size: 16, color: NafarColors.textMuted),
            const SizedBox(width: NafarSpacing.xs),
            Expanded(child: Text(l10n.progressPrivate, style: theme.textTheme.bodySmall)),
          ]),
        ],
      ),
    );
  }
}

/// "I am learning" / "Learned" for one verse (in the book and on the surah page).
class MemoButtons extends ConsumerWidget {
  const MemoButtons({super.key, required this.verse, this.onDark = false});

  final VerseRef verse;
  final bool onDark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final e = ref.watch(progressProvider.select((p) => p.entry(verse)));
    final ctrl = ref.read(progressProvider.notifier);
    final fg = onDark ? NafarBrand.ivory : null;
    return Wrap(spacing: NafarSpacing.sm, children: <Widget>[
      FilterChip(
        key: const Key('memo-learning'),
        avatar: Icon(Icons.psychology_alt_outlined, size: 18, color: fg),
        label: Text(l10n.memoLearning),
        selected: e != null && !e.learned,
        onSelected: (on) => on ? ctrl.learning(verse) : ctrl.forget(verse),
      ),
      FilterChip(
        key: const Key('memo-learned'),
        avatar: Icon(Icons.verified_outlined, size: 18, color: fg),
        label: Text(l10n.memoLearned),
        selected: e?.learned ?? false,
        onSelected: (on) => on ? ctrl.learned(verse) : ctrl.forget(verse),
      ),
    ]);
  }
}
