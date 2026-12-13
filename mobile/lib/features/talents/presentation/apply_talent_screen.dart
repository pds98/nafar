import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/talent.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../application/talents_controller.dart';

enum _Who { existing, me, child }

/// Apply to a competition: who recites (me, my child with consent, or a
/// candidate already registered), then send the recording.
class ApplyTalentScreen extends ConsumerStatefulWidget {
  const ApplyTalentScreen({super.key});

  @override
  ConsumerState<ApplyTalentScreen> createState() => _ApplyTalentScreenState();
}

class _ApplyTalentScreenState extends ConsumerState<ApplyTalentScreen> {
  Competition? _competition;
  _Who _who = _Who.me;
  Candidate? _existing;
  final _name = TextEditingController();
  final _region = TextEditingController();
  DateTime? _birth;
  bool _consent = false;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _name.dispose();
    _region.dispose();
    super.dispose();
  }

  bool get _valid {
    if (_competition == null) return false;
    if (_who == _Who.existing) return _existing != null;
    final filled = _name.text.trim().length >= 2 &&
        _region.text.trim().length >= 2 &&
        _birth != null;
    return filled && (_who == _Who.me || _consent);
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ctrl = ref.read(talentsControllerProvider.notifier);
    try {
      final id = await ctrl.apply(
        competition: _competition!,
        existing: _who == _Who.existing ? _existing : null,
        isSelf: _who == _Who.me,
        fullName: _name.text.trim(),
        birthDate: _birth,
        region: _region.text.trim(),
        consent: _consent,
      );
      if (!mounted) return;
      context.pop();
      await ctrl.sendRecording(id); // the person chooses the recording now
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e;
        });
      }
    }
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _birth ?? DateTime(now.year - 12),
      firstDate: DateTime(now.year - 100),
      lastDate: DateTime(now.year - 3),
    );
    if (d != null) setState(() => _birth = d);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(talentsControllerProvider);
    final open = s.openCompetitions;
    final existing = s.candidates
        .where((c) => c.isSelf || c.consentActive)
        .toList(growable: false);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.talentsApply)),
      body: ListView(
        padding: const EdgeInsets.all(NafarSpacing.gutter),
        children: <Widget>[
          Text(l10n.talentsChooseCompetition,
              style: Theme.of(context).textTheme.titleMedium),
          if (open.isEmpty)
            Text(l10n.talentsNoOpenCompetition,
                style: const TextStyle(color: NafarColors.textMuted)),
          RadioGroup<String>(
            groupValue: _competition?.id,
            onChanged: (id) => setState(
                () => _competition = open.firstWhere((c) => c.id == id)),
            child: Column(children: <Widget>[
              for (final c in open)
                RadioListTile<String>(
                  key: Key('talents-competition-${c.id}'),
                  value: c.id,
                  title: Text(c.title),
                  subtitle: Text(
                    '${l10n.talentsRiwaya(c.riwaya == 'warsh' ? 'Warsh' : 'Hafs')} · '
                    '${l10n.talentsClosesOn(Fmt.dateTime(context, c.closesAt))}',
                  ),
                ),
            ]),
          ),
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.talentsWho, style: Theme.of(context).textTheme.titleMedium),
          RadioGroup<_Who>(
            groupValue: _who,
            onChanged: (v) => setState(() => _who = v!),
            child: Column(children: <Widget>[
              if (existing.isNotEmpty)
                RadioListTile<_Who>(
                  key: const Key('talents-who-existing'),
                  value: _Who.existing,
                  title: Text(l10n.talentsExisting),
                ),
              RadioListTile<_Who>(
                key: const Key('talents-who-me'),
                value: _Who.me,
                title: Text(l10n.talentsMe),
              ),
              RadioListTile<_Who>(
                key: const Key('talents-who-child'),
                value: _Who.child,
                title: Text(l10n.talentsMyChild),
              ),
            ]),
          ),
          if (_who == _Who.existing)
            RadioGroup<String>(
              groupValue: _existing?.id,
              onChanged: (id) => setState(
                  () => _existing = existing.firstWhere((c) => c.id == id)),
              child: Column(children: <Widget>[
                for (final c in existing)
                  RadioListTile<String>(
                    key: Key('talents-candidate-${c.id}'),
                    value: c.id,
                    title: Text(c.fullName),
                    subtitle: Text(c.region),
                  ),
              ]),
            ),
          if (_who != _Who.existing) ...<Widget>[
            const SizedBox(height: NafarSpacing.md),
            TextField(
              key: const Key('talents-name'),
              controller: _name,
              decoration: InputDecoration(labelText: l10n.talentsFullName),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: NafarSpacing.md),
            OutlinedButton.icon(
              key: const Key('talents-birth'),
              onPressed: _pickBirth,
              icon: const Icon(Icons.cake_outlined),
              label: Text(_birth == null
                  ? l10n.talentsBirthDate
                  : MaterialLocalizations.of(context)
                      .formatMediumDate(_birth!)),
            ),
            const SizedBox(height: NafarSpacing.md),
            TextField(
              key: const Key('talents-region'),
              controller: _region,
              decoration: InputDecoration(labelText: l10n.talentsRegion),
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (_who == _Who.child) ...<Widget>[
            const SizedBox(height: NafarSpacing.lg),
            Container(
              padding: const EdgeInsets.all(NafarSpacing.lg),
              decoration: BoxDecoration(
                color: NafarBrand.sage,
                borderRadius: BorderRadius.circular(NafarRadius.card),
              ),
              child: Text(l10n.talentsConsentText,
                  key: const Key('talents-consent-text')),
            ),
            CheckboxListTile(
              key: const Key('talents-consent'),
              value: _consent,
              onChanged: (v) => setState(() => _consent = v ?? false),
              title: Text(l10n.talentsConsentCheckbox),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: NafarSpacing.md),
            Text(errorMessage(context, _error!),
                key: const Key('talents-apply-error'),
                style: const TextStyle(color: NafarColors.danger)),
          ],
          const SizedBox(height: NafarSpacing.lg),
          FilledButton(
            key: const Key('talents-submit'),
            onPressed: _valid && !_busy ? _submit : null,
            child: Text(l10n.talentsSubmitApplication),
          ),
        ],
      ),
    );
  }
}
