import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import 'live_chat.dart';
import 'watch_widgets.dart';

/// Asks once more, then takes someone out of the live for good (until they are let in again).
Future<void> confirmTakeOut(BuildContext context, RecitalController ctrl, String userId, String name) async {
  final l10n = context.l10n;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.takeOutTitle(name)),
      content: Text(l10n.takeOutBody),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
        FilledButton(
          key: const Key('take-out-confirm'),
          style: FilledButton.styleFrom(backgroundColor: NafarColors.danger),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.takeOut),
        ),
      ],
    ),
  );
  if (ok == true) await ctrl.ban(userId);
}

/// Whether the person running this live may take [m] out: a moderator only by the host or the platform.
bool canTakeOut(Recital r, AudienceMember m) =>
    r.canModerate && m.userId != r.hostId && (r.canEnd || (!m.isModerator && m.userId != r.cohostId));

/// For the host, over the live: how many people are there now. Opens the list.
class LivePeopleChip extends ConsumerWidget {
  const LivePeopleChip({super.key, required this.recitalId});

  final String recitalId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(recitalControllerProvider(recitalId).select((s) => s.recital?.online ?? s.audience.where((m) => m.online).length));
    return Semantics(
      label: context.l10n.livePeopleTitle,
      child: TextButton.icon(
        key: const Key('live-people'),
        style: TextButton.styleFrom(
          foregroundColor: NafarBrand.ivory,
          backgroundColor: const Color(0x66081A24),
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        icon: const Icon(Icons.people_alt_outlined, size: 18),
        label: Text('$n', style: const TextStyle(fontWeight: FontWeight.w800)),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => FractionallySizedBox(heightFactor: 0.75, child: LivePeopleSheet(recitalId: recitalId)),
        ),
      ),
    );
  }
}

/// Everyone who joined the live: who is there now first, the latest to arrive at the top. The host
/// takes someone out from here, and lets them in again.
class LivePeopleSheet extends ConsumerStatefulWidget {
  const LivePeopleSheet({super.key, required this.recitalId});

  final String recitalId;

  @override
  ConsumerState<LivePeopleSheet> createState() => _LivePeopleSheetState();
}

class _LivePeopleSheetState extends ConsumerState<LivePeopleSheet> {
  List<TakenOut> _out = const <TakenOut>[];
  bool _acted = false; // only what went wrong here is said here, not a cut in the picture

  RecitalController get _ctrl => ref.read(recitalControllerProvider(widget.recitalId).notifier);

  @override
  void initState() {
    super.initState();
    unawaited(_loadOut());
  }

  Future<void> _loadOut() async {
    try {
      final out = await _ctrl.takenOut();
      if (mounted) setState(() => _out = out);
    } on Object {
      // the list of people stays usable without it
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(recitalControllerProvider(widget.recitalId));
    final r = s.recital;
    final stage = <String>{for (final sp in s.onStage) sp.userId};
    final people = <AudienceMember>[...s.audience]..sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        return b.joinedAt.compareTo(a.joinedAt);
      });
    final online = people.where((m) => m.online).length;
    return SafeArea(
      child: ListView(
        key: const Key('live-people-list'),
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
        children: <Widget>[
          Text(l10n.livePeopleTitle, style: Theme.of(context).textTheme.titleLarge),
          Text(l10n.livePeopleOnline(online), style: const TextStyle(color: NafarColors.textMuted)),
          if (_acted && s.error != null) WatchErrorText(s.error!),
          const SizedBox(height: NafarSpacing.sm),
          if (people.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: NafarSpacing.md),
              child: Text(l10n.regieAudienceEmpty, style: const TextStyle(color: NafarColors.textMuted)),
            ),
          for (final m in people)
            ListTile(
              key: Key('live-person-${m.userId}'),
              contentPadding: EdgeInsets.zero,
              leading: PersonAvatar(name: m.displayName, online: m.online),
              title: Text(m.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(<String>[
                if (!m.seated) l10n.recitalWaiting else if (m.online) l10n.liveOnline else l10n.liveAway,
                if (stage.contains(m.userId)) l10n.regieOnStage,
                if (m.isModerator) l10n.regieModerator,
                if (m.region.isNotEmpty) m.region,
              ].join(' · ')),
              trailing: r == null || !canTakeOut(r, m)
                  ? null
                  : TextButton(
                      key: Key('live-take-out-${m.userId}'),
                      style: TextButton.styleFrom(foregroundColor: NafarColors.danger),
                      onPressed: () async {
                        _acted = true;
                        await confirmTakeOut(context, _ctrl, m.userId, m.displayName);
                        await _loadOut();
                      },
                      child: Text(l10n.takeOut),
                    ),
            ),
          if (_out.isNotEmpty) ...<Widget>[
            const Divider(height: NafarSpacing.xl),
            Text(l10n.takenOutTitle, style: Theme.of(context).textTheme.titleSmall),
            for (final o in _out)
              ListTile(
                key: Key('live-out-${o.userId}'),
                contentPadding: EdgeInsets.zero,
                leading: PersonAvatar(name: o.displayName),
                title: Text(o.displayName),
                trailing: TextButton(
                  key: Key('live-let-back-${o.userId}'),
                  onPressed: () async {
                    _acted = true;
                    await _ctrl.letBack(o.userId);
                    await _loadOut();
                  },
                  child: Text(l10n.letBack),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// The initial in the person's colour, with a green dot while they are in the live.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.name, this.online = false});

  final String name;
  final bool online;

  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: <Widget>[
        CircleAvatar(
          backgroundColor: chatColorFor(name),
          child: Text(name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase(),
              style: const TextStyle(color: NafarBrand.navy, fontWeight: FontWeight.w900)),
        ),
        if (online)
          PositionedDirectional(
            end: -1,
            bottom: -1,
            child: Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                color: const Color(0xFF2ECC8F),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
      ]);
}

/// "Moussa a rejoint le live", for a few seconds, to the host and moderators only. Nothing appears
/// during a recitation: the list still shows everyone.
class LiveArrivals extends ConsumerStatefulWidget {
  const LiveArrivals({super.key, required this.recitalId});

  final String recitalId;

  static const showFor = Duration(seconds: 4);

  @override
  ConsumerState<LiveArrivals> createState() => _LiveArrivalsState();
}

class _LiveArrivalsState extends ConsumerState<LiveArrivals> {
  /// People already seen in this live (null until the first list): each is announced once.
  Set<String>? _known;
  List<String> _names = const <String>[];
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    final s = ref.read(recitalControllerProvider(widget.recitalId));
    if (s.audienceLoaded) _known = _online(s);
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  static Set<String> _online(RecitalViewState s) =>
      <String>{for (final m in s.audience) if (m.online && m.seated) m.userId};

  void _update(RecitalViewState s) {
    if (!s.audienceLoaded) return;
    final now = _online(s);
    final known = _known;
    _known = <String>{...?known, ...now};
    if (known == null || (s.recital?.recitationActive ?? false)) return;
    final fresh = <String>[
      for (final m in s.audience)
        if (now.contains(m.userId) && !known.contains(m.userId)) m.displayName
    ];
    if (fresh.isEmpty) return;
    setState(() => _names = fresh);
    _hide?.cancel();
    _hide = Timer(LiveArrivals.showFor, () {
      if (mounted) setState(() => _names = const <String>[]);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<RecitalViewState>(recitalControllerProvider(widget.recitalId), (_, s) => _update(s));
    final l10n = context.l10n;
    if (_names.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        key: const Key('live-arrival'),
        margin: const EdgeInsets.fromLTRB(NafarSpacing.md, 0, NafarSpacing.md, 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: const Color(0xB3073B32), borderRadius: BorderRadius.circular(16)),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          const Icon(Icons.waving_hand, size: 15, color: NafarBrand.gold),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              _names.length == 1
                  ? l10n.liveArrived(_names.first)
                  : l10n.liveArrivedMany(_names.first, _names.length - 1),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        ]),
      ),
    );
  }
}
