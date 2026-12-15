import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/api/idempotency.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/impact.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/simulated_badge.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/impact_controller.dart';
import '../data/impact_repository.dart';
import 'impact_widgets.dart';

final impactNeedProvider = FutureProvider.autoDispose.family<Need, String>(
    (ref, id) => ref.watch(impactRepositoryProvider).need(id));

/// One need: what it is for, how many learners it helps, the progress, and a
/// simulated promise of support. After the need is met, the daara's report.
class NeedScreen extends ConsumerWidget {
  const NeedScreen({super.key, required this.needId});

  final String needId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(impactNeedProvider(needId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.impactNeedTitle)),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(
            error: e,
            onRetry: () => ref.invalidate(impactNeedProvider(needId))),
        data: (n) => ListView(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter,
              NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
          children: <Widget>[
            Row(children: <Widget>[
              Icon(categoryIcon(n.category), color: NafarColors.primary),
              const SizedBox(width: NafarSpacing.sm),
              Expanded(
                child: Text(n.title,
                    style: Theme.of(context).textTheme.titleLarge),
              ),
            ]),
            const SizedBox(height: NafarSpacing.sm),
            Wrap(
              spacing: NafarSpacing.sm,
              runSpacing: NafarSpacing.xs,
              children: <Widget>[
                StatusPill(
                    label: needStatus(context, n.status).$1,
                    tone: needStatus(context, n.status).$2),
                StatusPill(
                    label: categoryName(context, n.category),
                    tone: PillTone.info),
              ],
            ),
            const SizedBox(height: NafarSpacing.md),
            InkWell(
              onTap: () => context.push(Routes.impactDaara(n.daaraId)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: NafarSpacing.xs),
                child: Row(children: <Widget>[
                  const Icon(Icons.mosque_outlined,
                      size: 18, color: NafarColors.textMuted),
                  const SizedBox(width: NafarSpacing.xs),
                  Expanded(
                    child: Text('${n.daaraName} · ${n.city}, ${n.region}',
                        style: const TextStyle(
                            decoration: TextDecoration.underline)),
                  ),
                ]),
              ),
            ),
            if (n.learnersHelped > 0) ...<Widget>[
              const SizedBox(height: NafarSpacing.xs),
              Text(l10n.impactLearnersHelped(n.learnersHelped)),
            ],
            if (n.description.isNotEmpty) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              Text(n.description),
            ],
            const SizedBox(height: NafarSpacing.lg),
            NeedProgress(need: n),
            if (n.report.isNotEmpty) ...<Widget>[
              const SizedBox(height: NafarSpacing.xl),
              Container(
                key: const Key('impact-report'),
                padding: const EdgeInsets.all(NafarSpacing.lg),
                decoration: BoxDecoration(
                  color: NafarColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(NafarRadius.card),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(l10n.impactReportTitle,
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: NafarSpacing.xs),
                    Text(n.report),
                  ],
                ),
              ),
            ],
            if (n.isOpen && !n.isMine) ...<Widget>[
              const SizedBox(height: NafarSpacing.xl),
              _PledgeForm(need: n),
            ],
          ],
        ),
      ),
    );
  }
}

class _PledgeForm extends ConsumerStatefulWidget {
  const _PledgeForm({required this.need});

  final Need need;

  @override
  ConsumerState<_PledgeForm> createState() => _PledgeFormState();
}

class _PledgeFormState extends ConsumerState<_PledgeForm> {
  static const _presets = <int>[1000, 2500, 5000, 10000];
  final _custom = TextEditingController();
  int? _amount;
  bool _busy = false;
  String? _error;
  String _key = IdempotencyKeys.generate();

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = _amount;
    if (amount == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    Object? err;
    try {
      await ref
          .read(impactRepositoryProvider)
          .pledge(widget.need.id, amount, idempotencyKey: _key);
    } catch (e) {
      err = e;
    }
    if (!mounted) return;
    final ok = err == null;
    setState(() {
      _busy = false;
      _error = ok ? null : impactError(context, err!);
    });
    if (ok) {
      _key = IdempotencyKeys.generate();
      ref.invalidate(impactNeedProvider(widget.need.id));
      ref.invalidate(impactControllerProvider);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              context.l10n.impactPledgeThanks(formatXof(context, amount)))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final remaining = widget.need.remainingXof;
    final amount = _amount;
    final valid = amount != null && amount >= 500 && amount <= remaining;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(children: <Widget>[
              Expanded(
                child: Text(l10n.impactPledgeTitle,
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              SimulatedBadge(label: l10n.impactSimulatedShort),
            ]),
            const SizedBox(height: NafarSpacing.xs),
            Text(l10n.impactPledgeExplain,
                style: const TextStyle(color: NafarColors.textMuted)),
            const SizedBox(height: NafarSpacing.md),
            Text(l10n.impactRemaining(formatXof(context, remaining))),
            const SizedBox(height: NafarSpacing.md),
            Wrap(
              spacing: NafarSpacing.sm,
              runSpacing: NafarSpacing.sm,
              children: <Widget>[
                for (final p in _presets.where((p) => p <= remaining))
                  ChoiceChip(
                    key: Key('impact-amount-$p'),
                    label: Text(formatXof(context, p)),
                    selected: _amount == p && _custom.text.isEmpty,
                    onSelected: (_) => setState(() {
                      _custom.clear();
                      _amount = p;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: NafarSpacing.md),
            TextField(
              key: const Key('impact-amount-custom'),
              controller: _custom,
              keyboardType: TextInputType.number,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(7),
              ],
              decoration: InputDecoration(
                labelText: l10n.impactOtherAmount,
                suffixText: 'FCFA',
              ),
              onChanged: (v) => setState(() => _amount = int.tryParse(v)),
            ),
            if (amount != null && amount > remaining) ...<Widget>[
              const SizedBox(height: NafarSpacing.xs),
              Text(l10n.impactErrAboveRemaining,
                  style: const TextStyle(color: NafarColors.danger)),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(_error!,
                  key: const Key('impact-pledge-error'),
                  style: const TextStyle(color: NafarColors.danger)),
            ],
            const SizedBox(height: NafarSpacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('impact-pledge'),
                onPressed: valid && !_busy ? _submit : null,
                icon: const Icon(Icons.volunteer_activism_outlined),
                label: Text(l10n.impactPledgeCta),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
