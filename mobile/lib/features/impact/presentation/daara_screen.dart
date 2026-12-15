import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/impact.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../data/impact_repository.dart';
import 'impact_widgets.dart';

final impactDaaraProvider = FutureProvider.autoDispose
    .family<DaaraDetail, String>(
        (ref, id) => ref.watch(impactRepositoryProvider).daara(id));

const _languageNames = <String, String>{
  'fr': 'Français',
  'en': 'English',
  'ar': 'العربية',
  'wo': 'Wolof',
};

/// A daara validated by the committee: where it is, roughly how many learners
/// and teachers, and its needs (open, met, closed with a report). No child's
/// name or photo.
class DaaraScreen extends ConsumerWidget {
  const DaaraScreen({super.key, required this.daaraId});

  final String daaraId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(impactDaaraProvider(daaraId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.impactDaaraTitle)),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(
            error: e,
            onRetry: () => ref.invalidate(impactDaaraProvider(daaraId))),
        data: (detail) {
          final d = detail.daara;
          final facts = <String>[
            if (d.learnersCount > 0) l10n.impactAboutLearners(d.learnersCount),
            if (d.teachersCount > 0) l10n.impactTeachers(d.teachersCount),
            if (d.riwayat.isNotEmpty)
              d.riwayat.map((r) => r == 'warsh' ? 'Warsh' : 'Hafs').join(', '),
            if (d.languages.isNotEmpty)
              d.languages.map((l) => _languageNames[l] ?? l).join(', '),
          ];
          return ListView(
            padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter,
                NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
            children: <Widget>[
              Text(d.name, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: NafarSpacing.xs),
              Text('${d.city} · ${d.region}',
                  style: const TextStyle(color: NafarColors.textMuted)),
              const SizedBox(height: NafarSpacing.sm),
              Row(children: <Widget>[
                const Icon(Icons.verified_outlined,
                    size: 18, color: NafarColors.primary),
                const SizedBox(width: NafarSpacing.xs),
                Expanded(child: Text(l10n.impactVerifiedByCommittee)),
              ]),
              if (facts.isNotEmpty) ...<Widget>[
                const SizedBox(height: NafarSpacing.md),
                Text(facts.join(' · ')),
              ],
              if (d.description.isNotEmpty) ...<Widget>[
                const SizedBox(height: NafarSpacing.md),
                Text(d.description),
              ],
              const SizedBox(height: NafarSpacing.xl),
              Text(l10n.impactNeedsOfDaara,
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: NafarSpacing.sm),
              if (detail.needs.isEmpty)
                Text(l10n.impactNoNeed,
                    style: const TextStyle(color: NafarColors.textMuted)),
              for (final n in detail.needs) NeedCard(need: n, showDaara: false),
            ],
          );
        },
      ),
    );
  }
}
