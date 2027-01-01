import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/impact.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/simulated_badge.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/impact_controller.dart';
import 'impact_widgets.dart';

/// Nafar Impact: needs of daaras validated by the committee, the daaras
/// themselves (alphabetical), my promises (simulated) and, for a
/// representative, their daara. No child's name or photo, no ranking.
class ImpactScreen extends ConsumerWidget {
  const ImpactScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(impactControllerProvider);
    final ctrl = ref.read(impactControllerProvider.notifier);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.impactTitle)),
      body: s.loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: ctrl.load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter,
                    NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(NafarSpacing.xl),
                    decoration: BoxDecoration(
                      color: NafarBrand.emerald,
                      borderRadius: BorderRadius.circular(NafarRadius.hero),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(l10n.impactHeadline,
                            style: text.titleLarge
                                ?.copyWith(color: NafarBrand.ivory)),
                        const SizedBox(height: NafarSpacing.sm),
                        Text(l10n.impactIntro,
                            style: const TextStyle(color: NafarBrand.sage)),
                        const SizedBox(height: NafarSpacing.md),
                        SimulatedBadge(label: l10n.impactSimulated, onDark: true),
                        if (s.summary != null) ...<Widget>[
                          const SizedBox(height: NafarSpacing.lg),
                          _Summary(summary: s.summary!),
                        ],
                      ],
                    ),
                  ),
                  if (s.error != null) ...<Widget>[
                    const SizedBox(height: NafarSpacing.md),
                    Text(impactError(context, s.error!),
                        key: const Key('impact-error'),
                        style: const TextStyle(color: NafarColors.danger)),
                  ],
                  const SizedBox(height: NafarSpacing.xl),
                  Text(l10n.impactNeedsTitle, style: text.titleMedium),
                  const SizedBox(height: NafarSpacing.sm),
                  if (s.needs.isEmpty)
                    Text(l10n.impactNoNeed,
                        key: const Key('impact-no-need'),
                        style: const TextStyle(color: NafarColors.textMuted)),
                  for (final n in s.needs) NeedCard(need: n),
                  if (s.pledges.isNotEmpty) ...<Widget>[
                    const SizedBox(height: NafarSpacing.xl),
                    Text(l10n.impactMyPledges, style: text.titleMedium),
                    const SizedBox(height: NafarSpacing.sm),
                    for (final p in s.pledges) _PledgeTile(pledge: p),
                  ],
                  const SizedBox(height: NafarSpacing.xl),
                  Text(l10n.impactDaarasTitle, style: text.titleMedium),
                  const SizedBox(height: NafarSpacing.sm),
                  if (s.daaras.isEmpty)
                    Text(l10n.impactNoDaara,
                        style: const TextStyle(color: NafarColors.textMuted)),
                  for (final d in s.daaras)
                    Card(
                      key: Key('impact-daara-${d.id}'),
                      margin: const EdgeInsets.only(bottom: NafarSpacing.sm),
                      child: ListTile(
                        leading: const Icon(Icons.mosque_outlined),
                        title: Text(d.name),
                        subtitle: Text('${d.city} · ${d.region}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(Routes.impactDaara(d.id)),
                      ),
                    ),
                  const SizedBox(height: NafarSpacing.xl),
                  Card(
                    color: NafarColors.surfaceAlt,
                    child: ListTile(
                      key: const Key('impact-represent'),
                      leading: const Icon(Icons.how_to_reg_outlined),
                      title: Text(s.mine.isEmpty
                          ? l10n.impactRepresentCta
                          : l10n.impactMyDaaras),
                      subtitle: Text(l10n.impactRepresentHint),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push(Routes.impactMine),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.summary});

  final ImpactSummary summary;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget stat(String value, String label) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(value,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(color: NafarBrand.goldLight)),
              Text(label,
                  style: const TextStyle(
                      color: NafarBrand.sage,
                      fontSize: NafarTypography.sizeXs)),
            ],
          ),
        );
    return Row(children: <Widget>[
      stat('${summary.daaras}', l10n.impactStatDaaras),
      stat('${summary.openNeeds}', l10n.impactStatOpen),
      stat('${summary.closedNeeds}', l10n.impactStatClosed),
    ]);
  }
}

class _PledgeTile extends ConsumerWidget {
  const _PledgeTile({required this.pledge});

  final Pledge pledge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = pledge;
    final canCancel =
        p.isActive && (p.need.status == 'open' || p.need.status == 'funded');
    return Card(
      key: Key('impact-pledge-${p.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(children: <Widget>[
              Expanded(
                child: Text(formatXof(context, p.amountXof),
                    style: Theme.of(context).textTheme.titleSmall),
              ),
              StatusPill(
                label: p.isActive
                    ? l10n.impactPledgePromised
                    : l10n.impactPledgeCancelled,
                tone: p.isActive ? PillTone.success : PillTone.neutral,
              ),
            ]),
            const SizedBox(height: NafarSpacing.xs),
            Text('${p.need.title} · ${p.need.daaraName}'),
            if (p.need.report.isNotEmpty) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(l10n.impactReportTitle,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(p.need.report),
            ],
            if (canCancel)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: Key('impact-cancel-${p.id}'),
                  onPressed: () => ref
                      .read(impactControllerProvider.notifier)
                      .cancelPledge(p.id),
                  child: Text(l10n.impactCancelPledge),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
