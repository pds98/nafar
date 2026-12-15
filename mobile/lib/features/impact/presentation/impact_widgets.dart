import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/models/impact.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/status_pill.dart';

const impactCategories = <String>[
  'food',
  'books',
  'lighting',
  'water',
  'health',
  'shelter',
  'teacher_support',
  'other',
];

/// "12 500 FCFA", grouped the local way.
String formatXof(BuildContext context, int amount) {
  final locale = intlLocaleFor(Localizations.localeOf(context));
  return '${NumberFormat.decimalPattern(locale).format(amount)} FCFA';
}

String categoryName(BuildContext context, String c) {
  final l10n = context.l10n;
  return switch (c) {
    'food' => l10n.impactCatFood,
    'books' => l10n.impactCatBooks,
    'lighting' => l10n.impactCatLighting,
    'water' => l10n.impactCatWater,
    'health' => l10n.impactCatHealth,
    'shelter' => l10n.impactCatShelter,
    'teacher_support' => l10n.impactCatTeachers,
    _ => l10n.impactCatOther,
  };
}

IconData categoryIcon(String c) => switch (c) {
      'food' => Icons.rice_bowl_outlined,
      'books' => Icons.menu_book_outlined,
      'lighting' => Icons.lightbulb_outline,
      'water' => Icons.water_drop_outlined,
      'health' => Icons.healing_outlined,
      'shelter' => Icons.roofing_outlined,
      'teacher_support' => Icons.school_outlined,
      _ => Icons.volunteer_activism_outlined,
    };

(String, PillTone) needStatus(BuildContext context, String s) {
  final l10n = context.l10n;
  return switch (s) {
    'pending' => (l10n.impactNeedPending, PillTone.warning),
    'open' => (l10n.impactNeedOpen, PillTone.success),
    'funded' => (l10n.impactNeedFunded, PillTone.info),
    'closed' => (l10n.impactNeedClosed, PillTone.neutral),
    'rejected' => (l10n.impactNeedRejected, PillTone.danger),
    _ => (l10n.impactNeedWithdrawn, PillTone.neutral),
  };
}

(String, PillTone) daaraStatus(BuildContext context, String s) {
  final l10n = context.l10n;
  return switch (s) {
    'approved' => (l10n.impactDaaraApproved, PillTone.success),
    'rejected' => (l10n.impactDaaraRejected, PillTone.danger),
    'suspended' => (l10n.impactDaaraSuspended, PillTone.danger),
    _ => (l10n.impactDaaraPending, PillTone.warning),
  };
}

/// Impact error codes first, then the app-wide messages.
String impactError(BuildContext context, Object error) {
  final l10n = context.l10n;
  final e = ApiException.from(error);
  return switch (e.code) {
    'above_remaining' => l10n.impactErrAboveRemaining,
    'need_not_open' => l10n.impactErrNotOpen,
    'own_daara' => l10n.impactErrOwnDaara,
    'too_many_daaras' => l10n.impactErrTooManyDaaras,
    'too_many_needs' => l10n.impactErrTooManyNeeds,
    'has_pledges' => l10n.impactErrHasPledges,
    'payments_unavailable' => l10n.impactErrPayments,
    _ => errorMessage(context, error),
  };
}

/// Progress towards the goal. Shown for one need at a time, never to compare.
class NeedProgress extends StatelessWidget {
  const NeedProgress({super.key, required this.need});

  final Need need;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        LinearProgressIndicator(
          value: need.progress,
          minHeight: 6,
          borderRadius: BorderRadius.circular(NafarRadius.pill),
          semanticsLabel: l10n.impactProgress(
              formatXof(context, need.pledgedXof),
              formatXof(context, need.targetXof)),
        ),
        const SizedBox(height: NafarSpacing.xs),
        Text(
          l10n.impactProgress(formatXof(context, need.pledgedXof),
              formatXof(context, need.targetXof)),
          style: const TextStyle(color: NafarColors.textMuted),
        ),
      ],
    );
  }
}

class NeedCard extends StatelessWidget {
  const NeedCard({super.key, required this.need, this.showDaara = true});

  final Need need;
  final bool showDaara;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final n = need;
    final (label, tone) = needStatus(context, n.status);
    return Card(
      key: Key('impact-need-${n.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(NafarRadius.card),
        onTap: () => context.push(Routes.impactNeed(n.id)),
        child: Padding(
          padding: const EdgeInsets.all(NafarSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(children: <Widget>[
                Icon(categoryIcon(n.category), color: NafarColors.primary),
                const SizedBox(width: NafarSpacing.sm),
                Expanded(
                  child: Text(n.title,
                      style: Theme.of(context).textTheme.titleSmall),
                ),
                if (n.status != 'open') StatusPill(label: label, tone: tone),
              ]),
              const SizedBox(height: NafarSpacing.xs),
              Text(
                <String>[
                  if (showDaara) '${n.daaraName} · ${n.city}',
                  categoryName(context, n.category),
                  if (n.learnersHelped > 0)
                    l10n.impactLearnersHelped(n.learnersHelped),
                ].join(' · '),
                style: const TextStyle(color: NafarColors.textMuted),
              ),
              const SizedBox(height: NafarSpacing.md),
              NeedProgress(need: n),
            ],
          ),
        ),
      ),
    );
  }
}
