import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import '../data/watch_repository.dart';
import 'share_invite.dart';
import 'watch_widgets.dart';

/// A contest in one page: its name, who takes part, when. It creates the live and sends the
/// invitations; the control room opens next, with the contest ready.
class CreateContestScreen extends ConsumerStatefulWidget {
  const CreateContestScreen({super.key});

  @override
  ConsumerState<CreateContestScreen> createState() => _CreateContestScreenState();
}

class _CreateContestScreenState extends ConsumerState<CreateContestScreen> {
  static const _maxPeople = 8;
  static const _places = 1000;

  final _title = TextEditingController();
  final _people = <String, Person>{};
  String _riwaya = 'hafs';
  RecitalAudience _audience = RecitalAudience.public;
  DateTime? _when; // null: now
  bool _named = false;
  bool _sending = false;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_named) {
      _named = true;
      _title.text = context.l10n.contestNameDefault;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    await showInvitePeopleSheet(
      context,
      hint: context.l10n.contestInviteHelp,
      max: _maxPeople - _people.length,
      already: _people.values.toList(),
      onInvite: (people) async {
        setState(() => _people.addAll(<String, Person>{for (final p in people) p.userId: p}));
        return people.length;
      },
    );
  }

  Future<void> _later() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _when ?? now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(_when ?? now.add(const Duration(hours: 1))));
    if (time == null || !mounted) return;
    setState(() => _when = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Future<void> _create() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final repo = ref.read(watchRepositoryProvider);
      final r = await repo.createRecital(
        title: _title.text.trim(),
        scheduledAt: _when ?? DateTime.now(),
        riwaya: _riwaya,
        audience: _audience,
        capacity: _places,
        speakPolicy: SpeakPolicy.invited,
      );
      ref
        ..invalidate(myRecitalsProvider)
        ..invalidate(openRecitalsProvider);
      try {
        await repo.inviteToContest(r.id, _people.keys.toList());
      } on Object catch (e) {
        // The live exists: the invitations are sent again from its control room, never a second live.
        if (mounted) {
          messenger.showSnackBar(SnackBar(content: Text(l10n.contestInviteFailed(watchError(context, e)))));
        }
      }
      if (mounted) context.go(Routes.watchRegie(r.id));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final titles = Theme.of(context).textTheme.titleMedium;
    final ready = _title.text.trim().length >= 3 && _people.length >= 2 && !_sending;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.contestCreate)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.all(NafarSpacing.gutter), children: <Widget>[
            Text(l10n.contestYouModerate, style: const TextStyle(height: 1.45)),
            const SizedBox(height: NafarSpacing.lg),
            TextField(
              key: const Key('contest-title'),
              controller: _title,
              maxLength: 160,
              decoration: InputDecoration(labelText: l10n.contestName, counterText: ''),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: NafarSpacing.section),
            Text(l10n.contestWhoRecites, style: titles),
            const SizedBox(height: NafarSpacing.xs),
            Text(l10n.contestInviteHelp, style: Theme.of(context).textTheme.bodySmall),
            for (final p in _people.values)
              ListTile(
                key: Key('contest-person-${p.userId}'),
                contentPadding: EdgeInsets.zero,
                leading: InitialsAvatar(p.displayName, size: 40),
                title: Text(p.displayName),
                subtitle: p.region.isEmpty ? null : Text(p.region),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: l10n.regieRemove,
                  onPressed: () => setState(() => _people.remove(p.userId)),
                ),
              ),
            const SizedBox(height: NafarSpacing.sm),
            OutlinedButton.icon(
              key: const Key('contest-add'),
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: Text(l10n.contestAddPeople),
              onPressed: _people.length < _maxPeople ? _add : null,
            ),
            const SizedBox(height: NafarSpacing.section),
            Text(l10n.contestWhen, style: titles),
            const SizedBox(height: NafarSpacing.sm),
            Wrap(spacing: NafarSpacing.sm, children: <Widget>[
              ChoiceChip(
                key: const Key('contest-now'),
                label: Text(l10n.contestNow),
                selected: _when == null,
                onSelected: (_) => setState(() => _when = null),
              ),
              ChoiceChip(
                key: const Key('contest-later'),
                label: Text(_when == null ? l10n.contestLater : Fmt.shortDateTime(context, _when!)),
                selected: _when != null,
                onSelected: (_) => _later(),
              ),
            ]),
            const SizedBox(height: NafarSpacing.section),
            Text(l10n.createWho, style: titles),
            const SizedBox(height: NafarSpacing.sm),
            Wrap(spacing: NafarSpacing.sm, children: <Widget>[
              for (final a in RecitalAudience.values)
                ChoiceChip(
                  key: Key('contest-audience-${a.wire}'),
                  label: Text(audienceLabel(context, a)),
                  selected: _audience == a,
                  onSelected: (_) => setState(() => _audience = a),
                ),
            ]),
            const SizedBox(height: NafarSpacing.section),
            SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'hafs', label: Text('Hafs')),
                ButtonSegment<String>(value: 'warsh', label: Text('Warsh')),
              ],
              selected: <String>{_riwaya},
              onSelectionChanged: (v) => setState(() => _riwaya = v.first),
            ),
            if (_error != null)
              Padding(padding: const EdgeInsets.only(top: NafarSpacing.md), child: WatchErrorText(_error!)),
            const SizedBox(height: NafarSpacing.section),
            if (_people.length < 2)
              Padding(
                padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
                child: Text(l10n.contestErrTwo, style: Theme.of(context).textTheme.bodySmall),
              ),
            FilledButton.icon(
              key: const Key('contest-create'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              icon: const Icon(Icons.emoji_events_outlined),
              label: Text(l10n.contestCreateSend),
              onPressed: ready ? _create : null,
            ),
          ]),
        ),
      ),
    );
  }
}
