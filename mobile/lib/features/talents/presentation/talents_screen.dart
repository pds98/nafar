import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/talent.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/talents_controller.dart';

/// "Mon espace › Nafar Talents": my auditions, my candidates (and consent).
class TalentsScreen extends ConsumerWidget {
  const TalentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(talentsControllerProvider);
    final ctrl = ref.read(talentsControllerProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.talentsTitle)),
      floatingActionButton: s.openCompetitions.isEmpty
          ? null
          : FloatingActionButton.extended(
              key: const Key('talents-apply'),
              onPressed: () => context.push(Routes.talentsApply),
              icon: const Icon(Icons.mic_none_outlined),
              label: Text(l10n.talentsApply),
            ),
      body: s.loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: ctrl.load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter,
                    NafarSpacing.md, NafarSpacing.gutter, 96),
                children: <Widget>[
                  Text(l10n.talentsIntro,
                      style: const TextStyle(color: NafarColors.textMuted)),
                  if (s.error != null) ...<Widget>[
                    const SizedBox(height: NafarSpacing.md),
                    Text(
                      errorMessage(context, s.error!),
                      key: const Key('talents-error'),
                      style: const TextStyle(color: NafarColors.danger),
                    ),
                  ],
                  const SizedBox(height: NafarSpacing.lg),
                  Text(l10n.talentsMySubmissions,
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: NafarSpacing.sm),
                  if (s.submissions.isEmpty)
                    Text(
                      s.openCompetitions.isEmpty
                          ? l10n.talentsNoOpenCompetition
                          : l10n.talentsNoSubmission,
                      key: const Key('talents-empty'),
                      style: const TextStyle(color: NafarColors.textMuted),
                    ),
                  for (final sub in s.submissions)
                    _SubmissionCard(
                      sub: sub,
                      upload: s.uploads[sub.id],
                      onSend: () => ctrl.sendRecording(sub.id),
                    ),
                  if (s.candidates.isNotEmpty) ...<Widget>[
                    const SizedBox(height: NafarSpacing.lg),
                    Text(l10n.talentsCandidates,
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: NafarSpacing.sm),
                    for (final c in s.candidates)
                      _CandidateCard(
                        candidate: c,
                        onRevoke: () => _confirmRevoke(context, ctrl, c),
                      ),
                  ],
                ],
              ),
            ),
    );
  }

  Future<void> _confirmRevoke(
      BuildContext context, TalentsController ctrl, Candidate c) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(l10n.talentsRevokeConfirm),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.talentsCancel),
          ),
          FilledButton(
            key: const Key('talents-revoke-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.talentsConfirm),
          ),
        ],
      ),
    );
    if (ok == true) await ctrl.revokeConsent(c.id);
  }
}

class _SubmissionCard extends StatelessWidget {
  const _SubmissionCard({
    required this.sub,
    required this.upload,
    required this.onSend,
  });

  final TalentSubmission sub;
  final UploadProgress? upload;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (label, tone) = switch (sub.status) {
      SubmissionStatus.uploading => (
          l10n.talentsStatusUploading,
          PillTone.info
        ),
      SubmissionStatus.processing => (
          l10n.talentsStatusProcessing,
          PillTone.info
        ),
      SubmissionStatus.ready => (l10n.talentsStatusReady, PillTone.success),
      SubmissionStatus.duplicate => (
          l10n.talentsStatusDuplicate,
          PillTone.warning
        ),
      SubmissionStatus.rejected => (
          l10n.talentsStatusRejected,
          PillTone.danger
        ),
      SubmissionStatus.withdrawn => (
          l10n.talentsStatusWithdrawn,
          PillTone.neutral
        ),
      SubmissionStatus.unknown => ('—', PillTone.neutral),
    };
    final reason = switch (sub.statusReason) {
      'no_audio' ||
      'unreadable' ||
      'too_long' ||
      'too_short' =>
        l10n.talentsReasonFile,
      'incomplete_at_close' => l10n.talentsReasonLate,
      _ => null,
    };
    final up = upload;
    final serverSent = (sub.uploadLength ?? 0) > 0
        ? (sub.uploadOffset ?? 0) * 100 ~/ sub.uploadLength!
        : 0;
    return Card(
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(sub.competitionTitle,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: NafarSpacing.xs),
            Text(sub.candidateName,
                style: const TextStyle(color: NafarColors.textMuted)),
            const SizedBox(height: NafarSpacing.sm),
            StatusPill(label: label, tone: tone),
            if (reason != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.xs),
              Text(reason,
                  style: const TextStyle(color: NafarColors.textMuted)),
            ],
            if (sub.status == SubmissionStatus.uploading) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              if (up != null) ...<Widget>[
                LinearProgressIndicator(
                  key: Key('talents-progress-${sub.id}'),
                  value: up.total == 0 ? null : up.sent / up.total,
                ),
                const SizedBox(height: NafarSpacing.xs),
                Text(l10n.talentsUploadProgress(up.percent)),
                if (up.failed) ...<Widget>[
                  const SizedBox(height: NafarSpacing.xs),
                  Text(l10n.talentsUploadFailed,
                      key: Key('talents-upload-failed-${sub.id}'),
                      style: const TextStyle(color: NafarColors.textMuted)),
                ],
              ],
              if (up == null || !up.running) ...<Widget>[
                const SizedBox(height: NafarSpacing.sm),
                FilledButton.icon(
                  key: Key('talents-send-${sub.id}'),
                  onPressed: onSend,
                  icon: const Icon(Icons.upload_outlined),
                  label: Text(up?.failed == true || serverSent > 0
                      ? l10n.talentsResumeUpload
                      : l10n.talentsSendRecording),
                ),
              ],
            ],
            if (sub.decision != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              Text(
                sub.decision == 'qualified'
                    ? l10n.talentsDecisionQualified
                    : l10n.talentsDecisionNotQualified,
                key: Key('talents-decision-${sub.id}'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
            if (sub.feedback != null && sub.feedback!.isNotEmpty) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(l10n.talentsFeedback,
                  style: const TextStyle(color: NafarColors.textMuted)),
              for (final f in sub.feedback!)
                Padding(
                  padding: const EdgeInsets.only(top: NafarSpacing.xs),
                  child: Text('« $f »'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CandidateCard extends StatelessWidget {
  const _CandidateCard({required this.candidate, required this.onRevoke});

  final Candidate candidate;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Card(
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(candidate.fullName,
                style: Theme.of(context).textTheme.titleSmall),
            Text(candidate.region,
                style: const TextStyle(color: NafarColors.textMuted)),
            if (!candidate.isSelf) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(
                candidate.consentActive
                    ? l10n.talentsConsentActive
                    : l10n.talentsConsentRevoked,
                key: Key('talents-consent-${candidate.id}'),
              ),
              if (candidate.consentActive)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: Key('talents-revoke-${candidate.id}'),
                    onPressed: onRevoke,
                    child: Text(l10n.talentsRevokeConsent),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
