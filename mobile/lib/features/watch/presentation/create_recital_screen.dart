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
import 'watch_widgets.dart';

/// Creating a recital: title, date, riwaya, how many people can watch, who
/// can come (everyone, followers, invitation code) and who can speak.
class CreateRecitalScreen extends ConsumerStatefulWidget {
  const CreateRecitalScreen({super.key});

  @override
  ConsumerState<CreateRecitalScreen> createState() => _CreateRecitalScreenState();
}

class _CreateRecitalScreenState extends ConsumerState<CreateRecitalScreen> {
  static const presets = <int>[50, 200, 500, 1000, 5000];

  final _title = TextEditingController();
  final _description = TextEditingController();
  final _capacity = TextEditingController(text: '200');
  DateTime _when = DateTime.now().add(const Duration(minutes: 30));
  String _riwaya = 'hafs';
  RecitalAudience _audience = RecitalAudience.public;
  SpeakPolicy _speak = SpeakPolicy.request;
  String _broadcast = 'phone';
  bool _replay = false;
  bool _sending = false;
  Object? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _capacity.dispose();
    super.dispose();
  }

  int? get _cap {
    final v = int.tryParse(_capacity.text.trim());
    return v == null || v < 1 || v > 50000 ? null : v;
  }

  Future<void> _pickWhen() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_when));
    if (time == null || !mounted) return;
    setState(() => _when = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Future<void> _create() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final r = await ref.read(watchRepositoryProvider).createRecital(
            title: _title.text.trim(),
            description: _description.text.trim(),
            scheduledAt: _when,
            riwaya: _riwaya,
            audience: _audience,
            capacity: _cap!,
            speakPolicy: _speak,
            broadcast: _broadcast,
            keepReplay: _replay,
          );
      ref
        ..invalidate(myRecitalsProvider)
        ..invalidate(openRecitalsProvider); // it shows in the Live tab at once
      // A clean path: Live tab > the recital > its control room. Back always ends in a tab with
      // the bottom bar (Accueil one tap away), wherever the "+" was pressed.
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
    final ready = _title.text.trim().length >= 3 && _cap != null && !_sending;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.createRecital)),
      body: ListView(
        padding: const EdgeInsets.all(NafarSpacing.gutter),
        children: <Widget>[
          TextField(
            key: const Key('create-title'),
            controller: _title,
            maxLength: 160,
            decoration: InputDecoration(labelText: l10n.createTitle, hintText: l10n.createTitleHint),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            controller: _description,
            maxLines: 2,
            maxLength: 1000,
            decoration: InputDecoration(labelText: l10n.postDescription),
          ),
          ListTile(
            key: const Key('create-when'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: Text(l10n.createWhen),
            subtitle: Text(Fmt.dateTime(context, _when)),
            onTap: _pickWhen,
          ),
          const SizedBox(height: NafarSpacing.sm),
          SegmentedButton<String>(
            segments: const <ButtonSegment<String>>[
              ButtonSegment<String>(value: 'hafs', label: Text('Hafs')),
              ButtonSegment<String>(value: 'warsh', label: Text('Warsh')),
            ],
            selected: <String>{_riwaya},
            onSelectionChanged: (v) => setState(() => _riwaya = v.first),
          ),
          const SizedBox(height: NafarSpacing.section),
          Text(l10n.createCapacity, style: Theme.of(context).textTheme.titleMedium),
          Text(l10n.createCapacityHint, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: NafarSpacing.sm),
          Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.sm, children: <Widget>[
            for (final p in presets)
              ChoiceChip(
                key: Key('create-cap-$p'),
                label: Text('$p'),
                selected: _cap == p,
                onSelected: (_) => setState(() => _capacity.text = '$p'),
              ),
          ]),
          const SizedBox(height: NafarSpacing.md),
          TextField(
            key: const Key('create-capacity'),
            controller: _capacity,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.createCapacityOther, errorText: _cap == null ? '1 – 50 000' : null),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: NafarSpacing.section),
          Text(l10n.createWho, style: Theme.of(context).textTheme.titleMedium),
          for (final a in RecitalAudience.values)
            RadioListTile<RecitalAudience>(
              key: Key('create-audience-${a.wire}'),
              contentPadding: EdgeInsets.zero,
              value: a,
              groupValue: _audience,
              title: Text(audienceLabel(context, a)),
              subtitle: Text(switch (a) {
                RecitalAudience.public => l10n.createAudiencePublicHint,
                RecitalAudience.followers => l10n.createAudienceFollowersHint,
                RecitalAudience.invite => l10n.createAudienceInviteHint,
              }),
              onChanged: (v) => setState(() => _audience = v!),
            ),
          const SizedBox(height: NafarSpacing.md),
          Text(l10n.createSpeak, style: Theme.of(context).textTheme.titleMedium),
          for (final sp in SpeakPolicy.values)
            RadioListTile<SpeakPolicy>(
              key: Key('create-speak-${sp.wire}'),
              contentPadding: EdgeInsets.zero,
              value: sp,
              groupValue: _speak,
              title: Text(switch (sp) {
                SpeakPolicy.none => l10n.createSpeakNone,
                SpeakPolicy.request => l10n.createSpeakRequest,
                SpeakPolicy.invited => l10n.createSpeakInvited,
              }),
              onChanged: (v) => setState(() => _speak = v!),
            ),
          const SizedBox(height: NafarSpacing.md),
          Text(l10n.createBroadcast, style: Theme.of(context).textTheme.titleMedium),
          RadioListTile<String>(
            key: const Key('create-broadcast-phone'),
            contentPadding: EdgeInsets.zero,
            value: 'phone',
            groupValue: _broadcast,
            title: Text(l10n.createBroadcastPhone),
            subtitle: Text(l10n.createBroadcastPhoneHint),
            onChanged: (v) => setState(() => _broadcast = v!),
          ),
          RadioListTile<String>(
            key: const Key('create-broadcast-encoder'),
            contentPadding: EdgeInsets.zero,
            value: 'encoder',
            groupValue: _broadcast,
            title: Text(l10n.createBroadcastEncoder),
            subtitle: Text(l10n.createBroadcastEncoderHint),
            onChanged: (v) => setState(() => _broadcast = v!),
          ),
          SwitchListTile(
              key: const Key('create-replay'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.createReplay),
              subtitle: Text(l10n.createReplayHint),
              value: _replay,
              onChanged: (v) => setState(() => _replay = v),
            ),
          if (_error != null) WatchErrorText(_error!),
          const SizedBox(height: NafarSpacing.md),
          FilledButton.icon(
            key: const Key('create-submit'),
            icon: const Icon(Icons.podcasts),
            label: Text(l10n.createSubmit),
            onPressed: ready ? _create : null,
          ),
          const SizedBox(height: NafarSpacing.sm),
          Text(l10n.createRulesNote, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
