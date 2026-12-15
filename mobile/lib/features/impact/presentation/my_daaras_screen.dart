import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/impact.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/impact_controller.dart';
import 'impact_widgets.dart';

const _maxDaaras = 3;

/// For the adult who represents a daara: propose it to the committee, then
/// publish its needs (validated too) and report what was done.
class MyDaarasScreen extends ConsumerWidget {
  const MyDaarasScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(impactControllerProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.impactMyDaaras)),
      floatingActionButton: s.loading || s.mine.length >= _maxDaaras
          ? null
          : FloatingActionButton.extended(
              key: const Key('impact-propose'),
              onPressed: () => _showSheet(context, const _DaaraForm()),
              icon: const Icon(Icons.add),
              label: Text(l10n.impactProposeDaara),
            ),
      body: s.loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter,
                  NafarSpacing.md, NafarSpacing.gutter, 96),
              children: <Widget>[
                Text(l10n.impactRepIntro,
                    style: const TextStyle(color: NafarColors.textMuted)),
                if (s.error != null) ...<Widget>[
                  const SizedBox(height: NafarSpacing.md),
                  Text(impactError(context, s.error!),
                      key: const Key('impact-mine-error'),
                      style: const TextStyle(color: NafarColors.danger)),
                ],
                const SizedBox(height: NafarSpacing.lg),
                if (s.mine.isEmpty)
                  Text(l10n.impactNoDaaraYet,
                      key: const Key('impact-no-daara-yet')),
                for (final d in s.mine) _MyDaaraCard(detail: d),
              ],
            ),
    );
  }
}

Future<void> _showSheet(BuildContext context, Widget child) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(NafarSpacing.gutter),
          child: child,
        ),
      ),
    );

class _MyDaaraCard extends ConsumerWidget {
  const _MyDaaraCard({required this.detail});

  final DaaraDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final d = detail.daara;
    final (label, tone) = daaraStatus(context, d.status);
    return Card(
      key: Key('impact-my-daara-${d.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.lg),
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(children: <Widget>[
              Expanded(
                child: Text(d.name,
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              StatusPill(label: label, tone: tone),
            ]),
            Text('${d.city} · ${d.region}',
                style: const TextStyle(color: NafarColors.textMuted)),
            if (d.reviewNote.isNotEmpty) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(l10n.impactCommitteeNote(d.reviewNote)),
            ],
            if (d.status == 'pending') ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(l10n.impactWaitingCommittee,
                  style: const TextStyle(color: NafarColors.textMuted)),
            ],
            if (d.isApproved) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              for (final n in detail.needs) _MyNeedTile(need: n),
              OutlinedButton.icon(
                key: Key('impact-add-need-${d.id}'),
                onPressed: () => _showSheet(context, _NeedForm(daaraId: d.id)),
                icon: const Icon(Icons.add),
                label: Text(l10n.impactAddNeed),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MyNeedTile extends ConsumerWidget {
  const _MyNeedTile({required this.need});

  final Need need;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final n = need;
    final (label, tone) = needStatus(context, n.status);
    final ctrl = ref.read(impactControllerProvider.notifier);
    final canClose = n.status == 'open' || n.status == 'funded';
    final canWithdraw = (n.status == 'pending' ||
            n.status == 'rejected' ||
            n.status == 'open') &&
        n.pledgedXof == 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(children: <Widget>[
            Expanded(
              child: InkWell(
                onTap: () => context.push(Routes.impactNeed(n.id)),
                child: Text(n.title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
            StatusPill(label: label, tone: tone),
          ]),
          Text(
            l10n.impactProgress(formatXof(context, n.pledgedXof),
                formatXof(context, n.targetXof)),
            style: const TextStyle(color: NafarColors.textMuted),
          ),
          if (n.reviewNote.isNotEmpty)
            Text(l10n.impactCommitteeNote(n.reviewNote)),
          if (canClose || canWithdraw)
            Wrap(spacing: NafarSpacing.sm, children: <Widget>[
              if (canClose)
                TextButton(
                  key: Key('impact-close-${n.id}'),
                  onPressed: () =>
                      _showSheet(context, _ReportForm(needId: n.id)),
                  child: Text(l10n.impactCloseNeed),
                ),
              if (canWithdraw)
                TextButton(
                  key: Key('impact-withdraw-${n.id}'),
                  onPressed: () => ctrl.withdrawNeed(n.id),
                  child: Text(l10n.impactWithdrawNeed),
                ),
            ]),
          const Divider(),
        ],
      ),
    );
  }
}

/// Shared submit logic: busy flag, error text, close the sheet on success.
mixin _SheetSubmit<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  String? error;

  Future<void> submit(Future<bool> Function(ImpactController) f) async {
    setState(() {
      busy = true;
      error = null;
    });
    final ctrl = ref.read(impactControllerProvider.notifier);
    final ok = await f(ctrl);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      return;
    }
    final e = ref.read(impactControllerProvider).error;
    ctrl.clearError();
    setState(() {
      busy = false;
      error = e == null ? null : impactError(context, e);
    });
  }

  Widget errorText() => error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: NafarSpacing.sm),
          child: Text(error!,
              key: const Key('impact-form-error'),
              style: const TextStyle(color: NafarColors.danger)),
        );
}

class _DaaraForm extends ConsumerStatefulWidget {
  const _DaaraForm();

  @override
  ConsumerState<_DaaraForm> createState() => _DaaraFormState();
}

class _DaaraFormState extends ConsumerState<_DaaraForm>
    with _SheetSubmit<_DaaraForm> {
  final _name = TextEditingController();
  final _region = TextEditingController();
  final _city = TextEditingController();
  final _description = TextEditingController();
  final _learners = TextEditingController();
  final _teachers = TextEditingController();
  bool _adult = false;
  bool _charter = false;

  @override
  void dispose() {
    for (final c in <TextEditingController>[
      _name,
      _region,
      _city,
      _description,
      _learners,
      _teachers
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final valid = _name.text.trim().length >= 3 &&
        _region.text.trim().length >= 2 &&
        _city.text.trim().length >= 2 &&
        _adult &&
        _charter;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(l10n.impactProposeDaara,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: NafarSpacing.md),
        TextField(
          key: const Key('impact-daara-name'),
          controller: _name,
          maxLength: 160,
          decoration: InputDecoration(labelText: l10n.impactFieldName),
          onChanged: (_) => setState(() {}),
        ),
        Row(children: <Widget>[
          Expanded(
            child: TextField(
              key: const Key('impact-daara-city'),
              controller: _city,
              maxLength: 100,
              decoration: InputDecoration(labelText: l10n.impactFieldCity),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: NafarSpacing.md),
          Expanded(
            child: TextField(
              key: const Key('impact-daara-region'),
              controller: _region,
              maxLength: 100,
              decoration: InputDecoration(labelText: l10n.impactFieldRegion),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ]),
        Row(children: <Widget>[
          Expanded(
            child: TextField(
              controller: _learners,
              keyboardType: TextInputType.number,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration: InputDecoration(labelText: l10n.impactFieldLearners),
            ),
          ),
          const SizedBox(width: NafarSpacing.md),
          Expanded(
            child: TextField(
              controller: _teachers,
              keyboardType: TextInputType.number,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              decoration: InputDecoration(labelText: l10n.impactFieldTeachers),
            ),
          ),
        ]),
        const SizedBox(height: NafarSpacing.md),
        TextField(
          controller: _description,
          maxLines: 3,
          maxLength: 3000,
          decoration: InputDecoration(labelText: l10n.impactFieldDescription),
        ),
        Container(
          padding: const EdgeInsets.all(NafarSpacing.md),
          decoration: BoxDecoration(
            color: NafarColors.warningBg,
            borderRadius: BorderRadius.circular(NafarRadius.card),
          ),
          child: Text(l10n.impactCharterText),
        ),
        CheckboxListTile(
          key: const Key('impact-adult'),
          contentPadding: EdgeInsets.zero,
          value: _adult,
          onChanged: (v) => setState(() => _adult = v ?? false),
          title: Text(l10n.impactAdultConfirm),
        ),
        CheckboxListTile(
          key: const Key('impact-charter'),
          contentPadding: EdgeInsets.zero,
          value: _charter,
          onChanged: (v) => setState(() => _charter = v ?? false),
          title: Text(l10n.impactCharterAccept),
        ),
        errorText(),
        const SizedBox(height: NafarSpacing.md),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('impact-daara-submit'),
            onPressed: valid && !busy
                ? () => submit((c) => c.proposeDaara(
                      name: _name.text.trim(),
                      region: _region.text.trim(),
                      city: _city.text.trim(),
                      description: _description.text.trim(),
                      learnersCount: int.tryParse(_learners.text) ?? 0,
                      teachersCount: int.tryParse(_teachers.text) ?? 0,
                    ))
                : null,
            child: Text(l10n.impactSendToCommittee),
          ),
        ),
      ],
    );
  }
}

class _NeedForm extends ConsumerStatefulWidget {
  const _NeedForm({required this.daaraId});

  final String daaraId;

  @override
  ConsumerState<_NeedForm> createState() => _NeedFormState();
}

class _NeedFormState extends ConsumerState<_NeedForm>
    with _SheetSubmit<_NeedForm> {
  final _title = TextEditingController();
  final _target = TextEditingController();
  final _learners = TextEditingController();
  final _description = TextEditingController();
  String _category = 'books';

  @override
  void dispose() {
    _title.dispose();
    _target.dispose();
    _learners.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final target = int.tryParse(_target.text) ?? 0;
    final valid =
        _title.text.trim().length >= 3 && target >= 1000 && target <= 50000000;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(l10n.impactAddNeed, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: NafarSpacing.xs),
        Text(l10n.impactNeedFormHint,
            style: const TextStyle(color: NafarColors.textMuted)),
        const SizedBox(height: NafarSpacing.md),
        TextField(
          key: const Key('impact-need-title'),
          controller: _title,
          maxLength: 160,
          decoration: InputDecoration(labelText: l10n.impactFieldNeedTitle),
          onChanged: (_) => setState(() {}),
        ),
        DropdownButtonFormField<String>(
          key: const Key('impact-need-category'),
          initialValue: _category,
          decoration: InputDecoration(labelText: l10n.impactFieldCategory),
          items: <DropdownMenuItem<String>>[
            for (final c in impactCategories)
              DropdownMenuItem<String>(
                  value: c, child: Text(categoryName(context, c))),
          ],
          onChanged: (v) => setState(() => _category = v ?? 'other'),
        ),
        const SizedBox(height: NafarSpacing.md),
        Row(children: <Widget>[
          Expanded(
            child: TextField(
              key: const Key('impact-need-target'),
              controller: _target,
              keyboardType: TextInputType.number,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(8),
              ],
              decoration: InputDecoration(
                  labelText: l10n.impactFieldTarget, suffixText: 'FCFA'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: NafarSpacing.md),
          Expanded(
            child: TextField(
              controller: _learners,
              keyboardType: TextInputType.number,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration:
                  InputDecoration(labelText: l10n.impactFieldLearnersHelped),
            ),
          ),
        ]),
        const SizedBox(height: NafarSpacing.md),
        TextField(
          controller: _description,
          maxLines: 3,
          maxLength: 3000,
          decoration: InputDecoration(labelText: l10n.impactFieldDescription),
        ),
        errorText(),
        const SizedBox(height: NafarSpacing.md),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('impact-need-submit'),
            onPressed: valid && !busy
                ? () => submit((c) => c.createNeed(
                      widget.daaraId,
                      title: _title.text.trim(),
                      category: _category,
                      targetXof: target,
                      learnersHelped: int.tryParse(_learners.text) ?? 0,
                      description: _description.text.trim(),
                    ))
                : null,
            child: Text(l10n.impactSendToCommittee),
          ),
        ),
      ],
    );
  }
}

class _ReportForm extends ConsumerStatefulWidget {
  const _ReportForm({required this.needId});

  final String needId;

  @override
  ConsumerState<_ReportForm> createState() => _ReportFormState();
}

class _ReportFormState extends ConsumerState<_ReportForm>
    with _SheetSubmit<_ReportForm> {
  final _report = TextEditingController();

  @override
  void dispose() {
    _report.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final valid = _report.text.trim().length >= 20;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(l10n.impactCloseNeed,
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: NafarSpacing.xs),
        Text(l10n.impactReportHint,
            style: const TextStyle(color: NafarColors.textMuted)),
        const SizedBox(height: NafarSpacing.md),
        TextField(
          key: const Key('impact-report-text'),
          controller: _report,
          maxLines: 5,
          maxLength: 3000,
          decoration: InputDecoration(labelText: l10n.impactReportTitle),
          onChanged: (_) => setState(() {}),
        ),
        errorText(),
        const SizedBox(height: NafarSpacing.md),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('impact-report-submit'),
            onPressed: valid && !busy
                ? () => submit(
                    (c) => c.closeNeed(widget.needId, _report.text.trim()))
                : null,
            child: Text(l10n.impactPublishReport),
          ),
        ),
      ],
    );
  }
}
