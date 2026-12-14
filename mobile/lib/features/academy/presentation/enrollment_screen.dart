import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/academy_controller.dart';
import 'academy_widgets.dart';

/// One learner in one course: each step with its state. The learner (or the
/// parent) says "learning" or "I know it"; only the teacher validates. Then
/// spaced reviews come back on their own.
class EnrollmentScreen extends ConsumerWidget {
  const EnrollmentScreen({super.key, required this.enrollmentId});

  final String enrollmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(academyControllerProvider);
    final ctrl = ref.read(academyControllerProvider.notifier);
    final e = s.enrollment(enrollmentId);
    if (e == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.academyMyLearning)),
        body: Center(
          child: s.loading
              ? const CircularProgressIndicator()
              : Text(l10n.academyNoEnrollment),
        ),
      );
    }
    final surahs = s.surahs[e.course.riwaya];
    final total = e.course.steps.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(e.course.title),
        actions: <Widget>[
          PopupMenuButton<String>(
            key: const Key('academy-enrollment-menu'),
            onSelected: (_) async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  content: Text(l10n.academyWithdrawConfirm),
                  actions: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text(l10n.talentsCancel),
                    ),
                    FilledButton(
                      key: const Key('academy-withdraw-confirm'),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text(l10n.talentsConfirm),
                    ),
                  ],
                ),
              );
              if (ok == true && await ctrl.withdraw(e.id) && context.mounted) {
                await Navigator.of(context).maybePop();
              }
            },
            itemBuilder: (_) => <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                  value: 'withdraw', child: Text(l10n.academyWithdraw)),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: ctrl.load,
        child: ListView(
          padding: const EdgeInsets.all(NafarSpacing.gutter),
          children: <Widget>[
            Row(children: <Widget>[
              Expanded(
                child: Text(
                  e.learner.isSelf
                      ? l10n.academyWith(e.course.teacherName)
                      : '${e.learner.fullName} · ${l10n.academyWith(e.course.teacherName)}',
                ),
              ),
              StatusPill(
                  label: riwayaName(e.course.riwaya), tone: PillTone.info),
            ]),
            const SizedBox(height: NafarSpacing.md),
            LinearProgressIndicator(
              value: total == 0 ? 0 : e.validated / total,
              minHeight: 8,
              borderRadius: BorderRadius.circular(NafarRadius.pill),
            ),
            const SizedBox(height: NafarSpacing.xs),
            Text(l10n.academyStepsValidated(e.validated, total)),
            const SizedBox(height: NafarSpacing.sm),
            Text(l10n.academyOnlyTeacher,
                style: const TextStyle(color: NafarColors.textMuted)),
            if (s.error != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              Text(academyError(context, s.error!),
                  style: const TextStyle(color: NafarColors.danger)),
            ],
            const SizedBox(height: NafarSpacing.lg),
            for (final step in e.course.steps)
              _StepCard(
                title: stepTitle(context, step, surahs),
                progress: e.progressOf(step.id),
                onState: (st) => ctrl.setStepState(e.id, step.id, st),
                onReview: (good) => ctrl.review(e.id, step.id, good: good),
              ),
          ],
        ),
      ),
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.title,
    required this.progress,
    required this.onState,
    required this.onReview,
  });

  final String title;
  final StepProgress progress;
  final Future<bool> Function(MemoState) onState;
  final Future<bool> Function(bool good) onReview;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = progress;
    final tone = switch (p.state) {
      MemoState.validated => PillTone.success,
      MemoState.ready => PillTone.warning,
      MemoState.learning => PillTone.info,
      null => PillTone.neutral,
    };
    return Card(
      key: Key('academy-step-${p.stepId}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: NafarSpacing.sm),
            Wrap(
                spacing: NafarSpacing.sm,
                runSpacing: NafarSpacing.sm,
                children: <Widget>[
                  StatusPill(
                      label: stepStateLabel(context, p.state), tone: tone),
                  if (p.reviewDue)
                    StatusPill(
                        label: l10n.academyReviewDue, tone: PillTone.warning),
                ]),
            if (p.teacherNote.isNotEmpty) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(l10n.academyTeacherNote(p.teacherNote),
                  style: const TextStyle(fontStyle: FontStyle.italic)),
            ],
            const SizedBox(height: NafarSpacing.md),
            switch (p.state) {
              null => OutlinedButton(
                  key: Key('academy-start-${p.stepId}'),
                  onPressed: () => onState(MemoState.learning),
                  child: Text(l10n.academyStart),
                ),
              MemoState.learning => FilledButton(
                  key: Key('academy-ready-${p.stepId}'),
                  onPressed: () => onState(MemoState.ready),
                  child: Text(l10n.academyMarkReady),
                ),
              MemoState.ready => OutlinedButton(
                  key: Key('academy-learning-${p.stepId}'),
                  onPressed: () => onState(MemoState.learning),
                  child: Text(l10n.academyBackToLearning),
                ),
              MemoState.validated when p.reviewDue => Wrap(
                  spacing: NafarSpacing.sm,
                  children: <Widget>[
                    FilledButton(
                      key: Key('academy-review-good-${p.stepId}'),
                      onPressed: () => onReview(true),
                      child: Text(l10n.academyReviewGood),
                    ),
                    OutlinedButton(
                      key: Key('academy-review-hard-${p.stepId}'),
                      onPressed: () => onReview(false),
                      child: Text(l10n.academyReviewHard),
                    ),
                  ],
                ),
              MemoState.validated => Text(
                  l10n.academyNextReview(
                      Fmt.shortDateTime(context, p.nextReviewAt)),
                  style: const TextStyle(color: NafarColors.textMuted),
                ),
            },
          ],
        ),
      ),
    );
  }
}
