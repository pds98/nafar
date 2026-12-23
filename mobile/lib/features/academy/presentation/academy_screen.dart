import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/academy_controller.dart';
import 'academy_widgets.dart';

/// "Coran" tab: Nafar Academy. My learning (self and children), then the
/// catalogue of courses by teachers validated by the committee.
class AcademyScreen extends ConsumerWidget {
  const AcademyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(academyControllerProvider);
    final ctrl = ref.read(academyControllerProvider.notifier);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.academyTitle)),
      body: s.loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: ctrl.load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter,
                    NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
                children: <Widget>[
                  Card(
                    key: const Key('academy-read-quran'),
                    color: NafarColors.primary,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: NafarSpacing.lg, vertical: NafarSpacing.sm),
                      leading: const Icon(Icons.auto_stories_outlined, color: NafarBrand.ivory),
                      title: Text(l10n.mushafOpen,
                          style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w600)),
                      subtitle: Text(l10n.mushafOpenHint,
                          style: const TextStyle(color: NafarBrand.ivory)),
                      trailing: const Icon(Icons.chevron_right, color: NafarBrand.ivory),
                      onTap: () => context.push(Routes.mushaf),
                    ),
                  ),
                  const SizedBox(height: NafarSpacing.sm),
                  Card(
                    key: const Key('academy-memorize'),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: NafarSpacing.lg, vertical: NafarSpacing.sm),
                      leading: const Icon(Icons.mic_none, color: NafarBrand.emerald),
                      title: Text(l10n.lessonHomeTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(l10n.lessonHomeHint),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push(Routes.memorize),
                    ),
                  ),
                  const SizedBox(height: NafarSpacing.sm),
                  Card(
                    key: const Key('academy-learn-islam'),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: NafarSpacing.lg, vertical: NafarSpacing.sm),
                      leading: const Icon(Icons.mosque_outlined, color: NafarBrand.emerald),
                      title: Text(l10n.learnTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(l10n.learnSubtitle),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push(Routes.learn),
                    ),
                  ),
                  const SizedBox(height: NafarSpacing.lg),
                  Text(l10n.academyIntro,
                      style: const TextStyle(color: NafarColors.textMuted)),
                  if (s.error != null) ...<Widget>[
                    const SizedBox(height: NafarSpacing.md),
                    Text(academyError(context, s.error!),
                        key: const Key('academy-error'),
                        style: const TextStyle(color: NafarColors.danger)),
                  ],
                  if (s.reviewsDue > 0) ...<Widget>[
                    const SizedBox(height: NafarSpacing.lg),
                    Container(
                      key: const Key('academy-reviews-due'),
                      padding: const EdgeInsets.all(NafarSpacing.lg),
                      decoration: BoxDecoration(
                        color: NafarColors.warningBg,
                        borderRadius: BorderRadius.circular(NafarRadius.card),
                      ),
                      child: Row(children: <Widget>[
                        const Icon(Icons.replay_outlined,
                            color: NafarColors.warning),
                        const SizedBox(width: NafarSpacing.md),
                        Expanded(
                            child: Text(l10n.academyReviewsDue(s.reviewsDue))),
                      ]),
                    ),
                  ],
                  const SizedBox(height: NafarSpacing.xl),
                  Text(l10n.academyMyLearning, style: text.titleMedium),
                  const SizedBox(height: NafarSpacing.sm),
                  if (s.enrollments.isEmpty)
                    Text(l10n.academyNoEnrollment,
                        key: const Key('academy-no-enrollment'),
                        style: const TextStyle(color: NafarColors.textMuted)),
                  for (final e in s.enrollments) _EnrollmentCard(e: e),
                  const SizedBox(height: NafarSpacing.xl),
                  Text(l10n.academyCourses, style: text.titleMedium),
                  const SizedBox(height: NafarSpacing.sm),
                  if (s.courses.isEmpty)
                    Text(l10n.academyNoCourse,
                        key: const Key('academy-no-course'),
                        style: const TextStyle(color: NafarColors.textMuted)),
                  for (final c in s.courses) CourseCard(course: c),
                ],
              ),
            ),
    );
  }
}

class _EnrollmentCard extends StatelessWidget {
  const _EnrollmentCard({required this.e});

  final Enrollment e;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final total = e.course.steps.length;
    return Card(
      key: Key('academy-enrollment-${e.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(NafarRadius.card),
        onTap: () => context.push(Routes.academyEnrollment(e.id)),
        child: Padding(
          padding: const EdgeInsets.all(NafarSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(children: <Widget>[
                Expanded(
                  child: Text(e.course.title,
                      style: Theme.of(context).textTheme.titleSmall),
                ),
                StatusPill(
                    label: riwayaName(e.course.riwaya), tone: PillTone.info),
              ]),
              const SizedBox(height: NafarSpacing.xs),
              Text(
                e.learner.isSelf
                    ? l10n.academyWith(e.course.teacherName)
                    : '${e.learner.fullName} · ${l10n.academyWith(e.course.teacherName)}',
                style: const TextStyle(color: NafarColors.textMuted),
              ),
              const SizedBox(height: NafarSpacing.md),
              LinearProgressIndicator(
                value: total == 0 ? 0 : e.validated / total,
                minHeight: 6,
                borderRadius: BorderRadius.circular(NafarRadius.pill),
              ),
              const SizedBox(height: NafarSpacing.xs),
              Text(l10n.academyStepsValidated(e.validated, total)),
              if (e.reviewsDue > 0) ...<Widget>[
                const SizedBox(height: NafarSpacing.sm),
                StatusPill(
                    label: l10n.academyReviewsDue(e.reviewsDue),
                    tone: PillTone.warning),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class CourseCard extends StatelessWidget {
  const CourseCard({super.key, required this.course});

  final Course course;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = course;
    final details = <String>[
      levelName(context, c.level),
      academyLanguageNames[c.language] ?? c.language,
      if (c.mode.isNotEmpty) c.mode,
    ].join(' · ');
    return Card(
      key: Key('academy-course-${c.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(NafarRadius.card),
        onTap: () => context.push(Routes.academyCourse(c.id)),
        child: Padding(
          padding: const EdgeInsets.all(NafarSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(children: <Widget>[
                Expanded(
                  child: Text(c.title,
                      style: Theme.of(context).textTheme.titleSmall),
                ),
                StatusPill(label: riwayaName(c.riwaya), tone: PillTone.info),
              ]),
              const SizedBox(height: NafarSpacing.xs),
              Text(l10n.academyWith(c.teacherName)),
              const SizedBox(height: NafarSpacing.xs),
              Text(details,
                  style: const TextStyle(color: NafarColors.textMuted)),
              const SizedBox(height: NafarSpacing.sm),
              StatusPill(
                label: c.seatsLeft > 0
                    ? l10n.academySeatsLeft(c.seatsLeft)
                    : l10n.academyFull,
                tone: c.seatsLeft > 0 ? PillTone.success : PillTone.neutral,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
