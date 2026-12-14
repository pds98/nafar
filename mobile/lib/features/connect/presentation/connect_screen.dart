import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/connect.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/status_pill.dart';
import '../../discover/presentation/nearby_centres.dart';
import '../application/connect_controller.dart';
import 'connect_widgets.dart';

/// "Communauté" tab: Nafar Connect. Lives in rooms (by time), my rooms and
/// public rooms (by name), then the centres near a chosen city.
///
/// Never a ranking: no list is sorted by members, audience or likes.
class ConnectScreen extends ConsumerWidget {
  const ConnectScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(connectHomeControllerProvider);
    final ctrl = ref.read(connectHomeControllerProvider.notifier);
    final text = Theme.of(context).textTheme;
    final profile = s.profile;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.discoverTitle)),
      body: s.loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: ctrl.load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter,
                    NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
                children: <Widget>[
                  Text(l10n.connectIntro,
                      style: const TextStyle(color: NafarColors.textMuted)),
                  if (s.error != null) ConnectErrorText(s.error!),
                  const SizedBox(height: NafarSpacing.lg),
                  if (profile == null)
                    const _JoinCard()
                  else if (profile.banned)
                    Text(l10n.connectBanned(profile.statusReason),
                        key: const Key('connect-banned'),
                        style: const TextStyle(color: NafarColors.danger))
                  else ...<Widget>[
                    Row(children: <Widget>[
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('connect-create'),
                          icon: const Icon(Icons.add),
                          label: Text(l10n.connectCreateRoom),
                          onPressed: () => _createRoom(context, ref),
                        ),
                      ),
                      const SizedBox(width: NafarSpacing.md),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('connect-code'),
                          icon: const Icon(Icons.vpn_key_outlined),
                          label: Text(l10n.connectJoinCode),
                          onPressed: () => _joinByCode(context, ref),
                        ),
                      ),
                    ]),
                    const SizedBox(height: NafarSpacing.xl),
                    Text(l10n.connectLivesNow, style: text.titleMedium),
                    const SizedBox(height: NafarSpacing.sm),
                    if (s.lives.isEmpty)
                      Text(l10n.connectNoLive,
                          style: const TextStyle(color: NafarColors.textMuted)),
                    for (final l in s.lives) LiveTile(live: l),
                    const SizedBox(height: NafarSpacing.xl),
                    Text(l10n.connectMyRooms, style: text.titleMedium),
                    const SizedBox(height: NafarSpacing.sm),
                    if (s.myRooms.isEmpty)
                      Text(l10n.connectNoRoom,
                          key: const Key('connect-no-room'),
                          style: const TextStyle(color: NafarColors.textMuted)),
                    for (final r in s.myRooms)
                      RoomCard(
                          room: r,
                          onTap: () => context.push(Routes.connectRoom(r.id))),
                    const SizedBox(height: NafarSpacing.xl),
                    Text(l10n.connectDiscover, style: text.titleMedium),
                    const SizedBox(height: NafarSpacing.sm),
                    if (s.discover.isEmpty)
                      Text(l10n.connectNoDiscover,
                          style: const TextStyle(color: NafarColors.textMuted)),
                    for (final r in s.discover)
                      RoomCard(
                          room: r,
                          onTap: () => context.push(Routes.connectRoom(r.id))),
                  ],
                  const SizedBox(height: NafarSpacing.xl),
                  const NearbyCentres(),
                ],
              ),
            ),
    );
  }

  Future<void> _joinByCode(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final field = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.connectJoinCode),
        content: TextField(
          key: const Key('connect-code-field'),
          controller: field,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: l10n.connectCodeLabel),
        ),
        actions: <Widget>[
          FilledButton(
            key: const Key('connect-code-join'),
            onPressed: () => Navigator.of(ctx).pop(field.text.trim()),
            child: Text(l10n.connectJoin),
          ),
        ],
      ),
    );
    field.dispose();
    if (code == null || code.isEmpty) return;
    final room =
        await ref.read(connectHomeControllerProvider.notifier).joinByCode(code);
    if (room != null && context.mounted) {
      await context.push(Routes.connectRoom(room.id));
    }
  }

  Future<void> _createRoom(BuildContext context, WidgetRef ref) async {
    final room = await showModalBottomSheet<Room>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _CreateRoomSheet(),
    );
    if (room != null && context.mounted) {
      await context.push(Routes.connectRoom(room.id));
    }
  }
}

/// A live in a room: on air first, then by time.
class LiveTile extends StatelessWidget {
  const LiveTile({super.key, required this.live, this.showRoom = true});

  final RoomLive live;
  final bool showRoom;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final l = live;
    final (label, tone) = switch (l.status) {
      RoomLiveStatus.live => (l10n.connectLiveNow, PillTone.danger),
      RoomLiveStatus.pendingReview => (
          l10n.connectStatusPending,
          PillTone.warning
        ),
      RoomLiveStatus.scheduled => (
          l10n.connectStatusScheduled(
              Fmt.shortDateTime(context, l.scheduledAt)),
          PillTone.info
        ),
      RoomLiveStatus.rejected => (l10n.connectStatusRejected, PillTone.neutral),
      RoomLiveStatus.ended => (l10n.connectStatusEnded, PillTone.neutral),
    };
    return Card(
      key: Key('connect-live-${l.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(NafarRadius.card),
        onTap: () => context.push(Routes.connectLive(l.roomId, l.id)),
        child: Padding(
          padding: const EdgeInsets.all(NafarSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(l.title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: NafarSpacing.xs),
              Text(
                showRoom
                    ? '${l.roomName} · ${l10n.connectHostedBy(l.hostName)}'
                    : l10n.connectHostedBy(l.hostName),
                style: const TextStyle(color: NafarColors.textMuted),
              ),
              const SizedBox(height: NafarSpacing.sm),
              Wrap(
                spacing: NafarSpacing.sm,
                runSpacing: NafarSpacing.xs,
                children: <Widget>[
                  StatusPill(label: label, tone: tone),
                  if (l.featuresMinor)
                    StatusPill(
                        label: l10n.connectChildPill, tone: PillTone.warning),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _JoinCard extends ConsumerStatefulWidget {
  const _JoinCard();

  @override
  ConsumerState<_JoinCard> createState() => _JoinCardState();
}

class _JoinCardState extends ConsumerState<_JoinCard> {
  final _name = TextEditingController();
  final _region = TextEditingController();
  bool _adult = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _region.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    setState(() => _busy = true);
    await ref.read(connectHomeControllerProvider.notifier).joinCommunity(
        displayName: _name.text.trim(), region: _region.text.trim());
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ok = _adult && _name.text.trim().length >= 2 && !_busy;
    return Card(
      key: const Key('connect-join-card'),
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(l10n.connectJoinTitle,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: NafarSpacing.md),
            TextField(
              key: const Key('connect-name'),
              controller: _name,
              maxLength: 80,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.connectDisplayName,
                helperText: l10n.connectDisplayNameHint,
              ),
            ),
            const SizedBox(height: NafarSpacing.sm),
            TextField(
              key: const Key('connect-region'),
              controller: _region,
              maxLength: 100,
              decoration: InputDecoration(labelText: l10n.connectRegion),
            ),
            const SizedBox(height: NafarSpacing.sm),
            Text(l10n.connectRules, key: const Key('connect-rules')),
            CheckboxListTile(
              key: const Key('connect-adult'),
              contentPadding: EdgeInsets.zero,
              value: _adult,
              onChanged: (v) => setState(() => _adult = v ?? false),
              title: Text(l10n.connectAdult),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            FilledButton(
              key: const Key('connect-join'),
              onPressed: ok ? _join : null,
              child: Text(l10n.connectJoin),
            ),
          ],
        ),
      ),
    );
  }
}

class _CreateRoomSheet extends ConsumerStatefulWidget {
  const _CreateRoomSheet();

  @override
  ConsumerState<_CreateRoomSheet> createState() => _CreateRoomSheetState();
}

class _CreateRoomSheetState extends ConsumerState<_CreateRoomSheet> {
  final _name = TextEditingController();
  String _kind = 'family';
  String _language = 'fr';
  bool _private = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    final room = await ref
        .read(connectHomeControllerProvider.notifier)
        .createRoom(
            kind: _kind,
            name: _name.text.trim(),
            language: _language,
            isPrivate: _kind == 'family' || _private);
    if (!mounted) return;
    setState(() => _busy = false);
    if (room != null) Navigator.of(context).pop(room);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = ref.watch(connectHomeControllerProvider).error;
    return Padding(
      padding: EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.lg,
          NafarSpacing.gutter, MediaQuery.viewInsetsOf(context).bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(l10n.connectCreateRoom,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: NafarSpacing.md),
          SegmentedButton<String>(
            key: const Key('connect-kind'),
            segments: <ButtonSegment<String>>[
              ButtonSegment<String>(
                  value: 'family',
                  icon: const Icon(Icons.family_restroom_outlined),
                  label: Text(l10n.connectKindFamily)),
              ButtonSegment<String>(
                  value: 'community',
                  icon: const Icon(Icons.groups_outlined),
                  label: Text(l10n.connectKindCommunity)),
            ],
            selected: <String>{_kind},
            onSelectionChanged: (v) => setState(() => _kind = v.first),
          ),
          const SizedBox(height: NafarSpacing.sm),
          if (_kind == 'family')
            Text(l10n.connectKindFamilyHelp,
                style: const TextStyle(color: NafarColors.textMuted))
          else
            SwitchListTile(
              key: const Key('connect-private'),
              contentPadding: EdgeInsets.zero,
              value: _private,
              onChanged: (v) => setState(() => _private = v),
              title: Text(l10n.connectPrivate),
            ),
          const SizedBox(height: NafarSpacing.sm),
          TextField(
            key: const Key('connect-room-name'),
            controller: _name,
            maxLength: 120,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: l10n.connectRoomName),
          ),
          DropdownButtonFormField<String>(
            key: const Key('connect-room-language'),
            initialValue: _language,
            decoration: InputDecoration(labelText: l10n.connectRoomLanguage),
            items: <DropdownMenuItem<String>>[
              for (final e in connectLanguageNames.entries)
                DropdownMenuItem<String>(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _language = v ?? 'fr'),
          ),
          if (error != null) ConnectErrorText(error),
          const SizedBox(height: NafarSpacing.lg),
          FilledButton(
            key: const Key('connect-room-create'),
            onPressed: _busy || _name.text.trim().length < 3 ? null : _create,
            child: Text(l10n.connectCreate),
          ),
        ],
      ),
    );
  }
}
