import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/prefs/app_prefs.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../application/guide_look.dart';
import '../data/learn_content.dart';
import 'guide_3d_screen.dart';
import 'learn_widgets.dart';

/// One guide: a short intro, then numbered steps, one idea per line.
class LearnTopicScreen extends StatelessWidget {
  const LearnTopicScreen({super.key, required this.topicId});

  final String topicId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = learnTopic(learnLang(context), topicId);
    if (t == null) {
      return Scaffold(appBar: AppBar(), body: Center(child: Text(l10n.learnAssistantNoMatch)));
    }
    final image = _images[t.id];
    return Scaffold(
      appBar: AppBar(title: Text(t.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          if (image != null) ...<Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(NafarRadius.card),
              child: AspectRatio(
                aspectRatio: 21 / 9,
                child: Image.asset(image, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
              ),
            ),
            const SizedBox(height: NafarSpacing.lg),
          ],
          Text(t.intro, style: const TextStyle(fontSize: 16, height: 1.5)),
          if (hasGuide3d(t.id)) ...<Widget>[
            const SizedBox(height: NafarSpacing.lg),
            _Open3d(topicId: t.id),
          ],
          for (final section in t.sections) ...<Widget>[
            LearnHeading(section.title),
            for (var i = 0; i < section.steps.length; i++)
              _Step(step: section.steps[i], index: section.numbered ? i + 1 : null),
          ],
          if (t.id == LearnIds.wudu || t.id == LearnIds.salat) ...<Widget>[
            const SizedBox(height: NafarSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: const Key('learn-see-rules'),
                icon: Icon(learnIcon(LearnIds.farata)),
                label: Text(l10n.learnSeeRules),
                onPressed: () => context.push(Routes.learnTopic(LearnIds.farata)),
              ),
            ),
          ],
          if (t.note != null) ...<Widget>[
            const SizedBox(height: NafarSpacing.xl),
            LearnNote(t.note!),
          ],
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.learnSchoolNote, style: const TextStyle(color: NafarColors.textMuted, fontSize: 13)),
        ],
      ),
    );
  }
}

const _images = <String, String>{
  LearnIds.wudu: 'assets/images/learn/wudu.webp',
  LearnIds.salat: 'assets/images/learn/salat.webp',
  LearnIds.makkah: 'assets/images/learn/makkah.webp',
};

class _Step extends ConsumerWidget {
  const _Step({required this.step, this.index});

  final LearnStep step;
  final int? index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final action = step.action;
    final riwaya = ref.watch(appPrefsProvider).riwaya == 'warsh' ? 'warsh' : 'hafs';
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.lg),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        SizedBox(
          width: 32,
          child: index == null
              ? const Padding(
                  padding: EdgeInsets.only(top: 7),
                  child: Icon(Icons.circle, size: 8, color: NafarBrand.gold),
                )
              : Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: NafarBrand.gold, shape: BoxShape.circle),
                  child: Text('$index',
                      style: const TextStyle(color: NafarBrand.navy, fontWeight: FontWeight.w800, fontSize: 13)),
                ),
        ),
        const SizedBox(width: NafarSpacing.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(step.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
            if (step.text.isNotEmpty) ...<Widget>[
              const SizedBox(height: 2),
              Text(step.text, style: const TextStyle(color: NafarColors.textMuted, height: 1.45)),
            ],
            if (step.arabic != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.md, vertical: NafarSpacing.sm),
                decoration: BoxDecoration(
                  color: NafarBrand.sage.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(step.arabic!,
                    textDirection: TextDirection.rtl,
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 19, height: 1.6, color: NafarBrand.emerald)),
              ),
            ],
            if (action != null)
              Padding(
                padding: const EdgeInsets.only(top: NafarSpacing.xs),
                child: TextButton.icon(
                  key: Key('learn-action-${action.name}'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                  icon: Icon(switch (action) {
                    LearnAction.fatiha => Icons.headphones_outlined,
                    LearnAction.farata => learnIcon(LearnIds.farata),
                    LearnAction.times => Icons.schedule,
                    LearnAction.wudu => learnIcon(LearnIds.wudu),
                    LearnAction.duas => learnIcon(LearnIds.duas),
                  }, size: 18),
                  label: Text(switch (action) {
                    LearnAction.fatiha => l10n.learnListenFatiha,
                    LearnAction.farata => l10n.learnSeeRules,
                    LearnAction.times => l10n.learnSeeTimes,
                    LearnAction.wudu => l10n.learnSeeWudu,
                    LearnAction.duas => l10n.learnSeeDuas,
                  }),
                  onPressed: () => switch (action) {
                    LearnAction.fatiha => context.push(Routes.mushafSurah(1, riwaya)),
                    LearnAction.farata => context.push(Routes.learnTopic(LearnIds.farata)),
                    LearnAction.times => context.push(Routes.learnTimes),
                    LearnAction.wudu => context.push(Routes.learnTopic(LearnIds.wudu)),
                    LearnAction.duas => context.push(Routes.learnTopic(LearnIds.duas)),
                  },
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// The way into the 3D guide: a dark card with the first 3D picture.
class _Open3d extends StatelessWidget {
  const _Open3d({required this.topicId});

  final String topicId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final first = guide3dFrames[topicId]!.values.first.first.first.image;
    return Material(
      color: NafarColors.stage,
      borderRadius: BorderRadius.circular(NafarRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const Key('learn-open-3d'),
        onTap: () => context.push(Routes.learnTopic3d(topicId)),
        child: Row(children: <Widget>[
          SizedBox(
            width: 92,
            height: 116,
            child: Consumer(
                builder: (_, ref, __) => Image.asset(guide3dAsset(first, ref.watch(guideLookProvider).dir),
                    fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink())),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(NafarSpacing.lg),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Row(children: <Widget>[
                  const Icon(Icons.view_in_ar_outlined, color: NafarBrand.gold, size: 20),
                  const SizedBox(width: NafarSpacing.sm),
                  Expanded(
                    child: Text(l10n.learn3dOpen,
                        style: const TextStyle(color: NafarColors.onStage, fontWeight: FontWeight.w800)),
                  ),
                ]),
                const SizedBox(height: NafarSpacing.xs),
                Text(l10n.learn3dOpenHint, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 13)),
              ]),
            ),
          ),
          const Padding(
            padding: EdgeInsetsDirectional.only(end: NafarSpacing.md),
            child: Icon(Icons.chevron_right, color: NafarColors.onStageMuted),
          ),
        ]),
      ),
    );
  }
}
