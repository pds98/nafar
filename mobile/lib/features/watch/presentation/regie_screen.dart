import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import 'broadcast_panel.dart';
import 'contest.dart';
import 'guest_tile.dart';
import 'live_join.dart';
import 'live_people.dart';
import 'share_invite.dart';
import 'watch_widgets.dart';

/// The host's control room (régie): start and end, the recitation switch,
/// who may speak, the audience, and the room settings (places, entries,
/// slow chat, blocked words, invitation code).
class RegieScreen extends ConsumerStatefulWidget {
  const RegieScreen({super.key, required this.recitalId});

  final String recitalId;

  @override
  ConsumerState<RegieScreen> createState() => _RegieScreenState();
}

class _RegieScreenState extends ConsumerState<RegieScreen> {
  final _words = TextEditingController();
  bool _wordsLoaded = false;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _confirmEnd(RecitalController ctrl) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.regieEnd),
        content: Text(l10n.regieEndConfirm),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
              key: const Key('regie-end-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.regieEnd)),
        ],
      ),
    );
    if (ok == true) await ctrl.end();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(recitalControllerProvider(widget.recitalId));
    final ctrl = ref.read(recitalControllerProvider(widget.recitalId).notifier);
    final r = s.recital;
    if (r != null && !_wordsLoaded && r.blockedWords != null) {
      _wordsLoaded = true;
      _words.text = r.blockedWords!.join(', ');
    }
    return Scaffold(
      appBar: AppBar(title: Text(l10n.regieTitle), actions: const <Widget>[HomeButton()]),
      body: r == null
          ? Center(child: s.error != null ? WatchErrorText(s.error!) : const CircularProgressIndicator())
          : !r.canModerate
              ? Center(child: Text(l10n.watchErrNotFound))
              : RefreshIndicator(
                  onRefresh: ctrl.refresh,
                  child: ListView(
                    padding: const EdgeInsets.all(NafarSpacing.gutter),
                    children: <Widget>[
                      Row(children: <Widget>[
                        Expanded(child: Text(r.title, style: Theme.of(context).textTheme.titleLarge)),
                        if (r.status == RecitalStatus.live) const LiveBadge(),
                      ]),
                      const SizedBox(height: NafarSpacing.md),
                      _Stats(recital: r, lights: r.onAir ? s.lightCount : null),
                      if (r.open) ...<Widget>[
                        const SizedBox(height: NafarSpacing.md),
                        Row(children: <Widget>[
                          if (r.canHost || r.isCohost) ...<Widget>[
                            Expanded(
                              child: FilledButton.icon(
                                key: const Key('regie-invite'),
                                icon: const Icon(Icons.person_add_alt_1_outlined),
                                label: Text(l10n.inviteAction),
                                onPressed: () => inviteToRecital(context, ref, r),
                              ),
                            ),
                            const SizedBox(width: NafarSpacing.sm),
                          ],
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('regie-share'),
                              icon: const Icon(Icons.ios_share),
                              label: Text(l10n.shareAction),
                              onPressed: () => shareRecital(context, r),
                            ),
                          ),
                        ]),
                      ],
                      if (s.error != null) WatchErrorText(s.error!),
                      if (s.requests.any((x) => x.status == SpeakStatus.pending))
                        JoinRequestBanner(recitalId: r.id),
                      const SizedBox(height: NafarSpacing.md),
                      _Controls(
                        recital: r,
                        onStart: ctrl.start,
                        onEnd: () => _confirmEnd(ctrl),
                        onRecitation: ctrl.setRecitation,
                      ),
                      if (r.open)
                        Padding(
                          padding: const EdgeInsets.only(top: NafarSpacing.md),
                          child: ContestBanner(widget.recitalId, staff: r.canModerate),
                        ),
                      // The host sees the guests here too (their sound goes on everywhere).
                      if (r.onAir && s.onStage.any((x) => !x.isMe)) ...<Widget>[
                        const SizedBox(height: NafarSpacing.md),
                        SizedBox(
                          key: const Key('regie-guests'),
                          height: 144,
                          child: ListView(scrollDirection: Axis.horizontal, children: <Widget>[
                            for (final sp in s.onStage)
                              if (!sp.isMe)
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(end: NafarSpacing.sm),
                                  child: GuestTile(sp, recitalId: r.id, key: Key('regie-tile-${sp.id}')),
                                ),
                          ]),
                        ),
                      ],
                      if (r.onAir && r.canHost) BroadcastPanel(key: ValueKey<String>('bp-${r.id}'), recital: r),
                      if (r.open) _MainStage(state: s, ctrl: ctrl),
                      _Section(title: l10n.regieRequests, count: s.requests.length),
                      if (s.requests.isEmpty)
                        _Empty(l10n.regieNoRequests)
                      else
                        for (final sp in s.requests)
                          _SpeakerTile(
                            speaker: sp,
                            actions: <Widget>[
                              if (sp.status == SpeakStatus.pending) ...<Widget>[
                                IconButton(
                                  key: Key('regie-accept-${sp.id}'),
                                  tooltip: l10n.regieAccept,
                                  color: NafarColors.success,
                                  icon: const Icon(Icons.check_circle),
                                  onPressed: () => ctrl.decide(sp, 'accept'),
                                ),
                                IconButton(
                                  key: Key('regie-refuse-${sp.id}'),
                                  tooltip: l10n.regieRefuse,
                                  color: NafarColors.danger,
                                  icon: const Icon(Icons.cancel_outlined),
                                  onPressed: () => ctrl.decide(sp, 'refuse'),
                                ),
                              ] else
                                Text(l10n.regieInvited, style: Theme.of(context).textTheme.bodySmall),
                            ],
                          ),
                      _Section(title: l10n.regieOnStage, count: s.onStage.length),
                      if (s.onStage.isEmpty)
                        _Empty(l10n.regieStageEmpty)
                      else
                        for (final sp in s.onStage)
                          _SpeakerTile(
                            speaker: sp,
                            actions: <Widget>[
                              IconButton(
                                key: Key('regie-mute-${sp.id}'),
                                tooltip: sp.muted ? l10n.regieUnmute : l10n.regieMute,
                                icon: Icon(sp.muted ? Icons.mic_off : Icons.mic),
                                onPressed: () => ctrl.decide(sp, sp.muted ? 'unmute' : 'mute'),
                              ),
                              IconButton(
                                key: Key('regie-remove-${sp.id}'),
                                tooltip: l10n.regieRemove,
                                icon: const Icon(Icons.logout),
                                onPressed: () => ctrl.decide(sp, 'remove'),
                              ),
                            ],
                          ),
                      _Section(title: l10n.regieAudience, count: s.audience.length),
                      if (s.audience.isEmpty)
                        _Empty(l10n.regieAudienceEmpty)
                      else
                        for (final m in s.audience)
                          ListTile(
                            key: Key('regie-member-${m.userId}'),
                            contentPadding: EdgeInsets.zero,
                            leading: PersonAvatar(name: m.displayName, online: m.online),
                            title: Text(m.displayName),
                            subtitle: Text(<String>[
                              if (m.region.isNotEmpty) m.region,
                              if (m.isModerator) l10n.regieModerator,
                              if (!m.seated) l10n.recitalWaiting else if (m.online) l10n.liveOnline,
                            ].join(' · ')),
                            trailing: m.userId == r.hostId
                                ? null
                                : PopupMenuButton<String>(
                                    key: Key('regie-menu-${m.userId}'),
                                    onSelected: (v) => switch (v) {
                                      'invite' => ctrl.invite(m.userId),
                                      'mod' => ctrl.makeModerator(m.userId),
                                      'cohost' => ctrl.inviteCohost(m.userId),
                                      _ => confirmTakeOut(context, ctrl, m.userId, m.displayName),
                                    },
                                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                                      if (m.seated && r.speakPolicy != SpeakPolicy.none)
                                        PopupMenuItem<String>(value: 'invite', child: Text(l10n.regieInvite)),
                                      if (r.canHost && !m.isModerator && m.seated && m.hasProfile)
                                        PopupMenuItem<String>(value: 'mod', child: Text(l10n.regieMakeModerator)),
                                      if (r.canHost && r.cohostId != m.userId && r.open)
                                        PopupMenuItem<String>(
                                            key: Key('regie-make-cohost-${m.userId}'),
                                            value: 'cohost',
                                            child: Text(l10n.regieMakeCohost)),
                                      if (canTakeOut(r, m))
                                        PopupMenuItem<String>(
                                          value: 'ban',
                                          child: Text(l10n.takeOut,
                                              style: const TextStyle(color: NafarColors.danger))),
                                    ],
                                  ),
                          ),
                      _Section(title: l10n.regieSettings),
                      SwitchListTile(
                        key: const Key('regie-entries'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.regieCloseEntries),
                        value: r.entriesClosed,
                        onChanged: (v) => ctrl.settings(<String, dynamic>{'entries_closed': v}),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.regieSlowMode),
                        trailing: DropdownButton<int>(
                          key: const Key('regie-slow'),
                          value: const <int>[0, 10, 30, 60, 120].contains(r.slowModeS) ? r.slowModeS : 0,
                          items: <DropdownMenuItem<int>>[
                            for (final v in const <int>[0, 10, 30, 60, 120])
                              DropdownMenuItem<int>(
                                  value: v, child: Text(v == 0 ? l10n.regieSlowOff : l10n.recitalSlowMode(v))),
                          ],
                          onChanged: (v) => ctrl.settings(<String, dynamic>{'slow_mode_s': v ?? 0}),
                        ),
                      ),
                      if (r.canHost)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.regiePlaces(r.capacity)),
                          trailing: OutlinedButton.icon(
                            key: const Key('regie-add-places'),
                            icon: const Icon(Icons.add),
                            label: const Text('50'),
                            onPressed: r.capacity + 50 > 50000
                                ? null
                                : () => ctrl.settings(<String, dynamic>{'capacity': r.capacity + 50}),
                          ),
                        ),
                      const SizedBox(height: NafarSpacing.sm),
                      TextField(
                        key: const Key('regie-words'),
                        controller: _words,
                        decoration: InputDecoration(
                          labelText: l10n.regieBlockedWords,
                          helperText: l10n.regieBlockedWordsHint,
                          suffixIcon: IconButton(
                            key: const Key('regie-words-save'),
                            tooltip: l10n.regieSave,
                            icon: const Icon(Icons.save_outlined),
                            onPressed: () => ctrl.settings(<String, dynamic>{
                              'blocked_words': _words.text
                                  .split(',')
                                  .map((w) => w.trim())
                                  .where((w) => w.isNotEmpty)
                                  .take(100)
                                  .toList(),
                            }),
                          ),
                        ),
                      ),
                      if (r.audience == RecitalAudience.invite) ...<Widget>[
                        const SizedBox(height: NafarSpacing.lg),
                        Card(
                          child: ListTile(
                            title: Text(l10n.regieInviteCode),
                            subtitle: SelectableText(r.inviteCode ?? '—',
                                key: const Key('regie-code'),
                                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 3)),
                            trailing: Wrap(children: <Widget>[
                              IconButton(
                                tooltip: l10n.watchShare,
                                icon: const Icon(Icons.copy),
                                onPressed: r.inviteCode == null
                                    ? null
                                    : () async {
                                        await Clipboard.setData(ClipboardData(text: r.inviteCode!));
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(content: Text(l10n.watchLinkCopied)));
                                        }
                                      },
                              ),
                              if (r.canHost)
                                IconButton(
                                  key: const Key('regie-new-code'),
                                  tooltip: l10n.regieNewCode,
                                  icon: const Icon(Icons.refresh),
                                  onPressed: ctrl.newInviteCode,
                                ),
                            ]),
                          ),
                        ),
                      ],
                      const SizedBox(height: NafarSpacing.xxl),
                    ],
                  ),
                ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.recital, this.lights});

  final Recital recital;

  /// Lights received while on air.
  final int? lights;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = recital;
    Widget cell(String value, String label, {Key? key}) => Expanded(
          child: Container(
            key: key,
            padding: const EdgeInsets.all(NafarSpacing.md),
            decoration: BoxDecoration(
              color: NafarColors.surfaceAlt,
              borderRadius: BorderRadius.circular(NafarRadius.control),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(value, maxLines: 1, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        );
    return Row(children: <Widget>[
      cell('${r.seatsTaken ?? '—'} / ${r.capacity}', l10n.regieSeated, key: const Key('regie-seated')),
      const SizedBox(width: NafarSpacing.sm),
      cell('${r.waiting ?? 0}', l10n.regieWaitingLabel),
      const SizedBox(width: NafarSpacing.sm),
      cell('${lights ?? r.lights ?? 0}', l10n.liveLightsReceived, key: const Key('regie-lights')),
    ]);
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.recital, required this.onStart, required this.onEnd, required this.onRecitation});

  final Recital recital;
  final VoidCallback onStart;
  final VoidCallback onEnd;
  final ValueChanged<bool> onRecitation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = recital;
    if (r.status == RecitalStatus.ended || r.status == RecitalStatus.cancelled) {
      final replay = switch (r.replayState) {
        'waiting' || 'downloading' => l10n.replayPreparing,
        'imported' => l10n.replayInReview,
        'none' || 'failed' => l10n.replayNone,
        _ => null,
      };
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(r.endedByTeam ? l10n.liveEndedByTeam : l10n.recitalEnded, style: Theme.of(context).textTheme.titleMedium),
        if (r.keepReplay && r.replayClipId != null)
          Text(l10n.replayPublished, key: const Key('regie-replay'))
        else if (r.keepReplay && replay != null)
          Text(replay, key: const Key('regie-replay')),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Row(children: <Widget>[
        if (r.status == RecitalStatus.scheduled && r.canHost)
          Expanded(
            child: FilledButton.icon(
              key: const Key('regie-start'),
              icon: const Icon(Icons.podcasts),
              label: Text(l10n.regieStart),
              onPressed: onStart,
            ),
          ),
        if (r.status == RecitalStatus.scheduled && r.canHost) const SizedBox(width: NafarSpacing.sm),
        if (r.canEnd)
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('regie-end'),
              style: OutlinedButton.styleFrom(foregroundColor: NafarColors.danger),
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text(l10n.regieEnd),
              onPressed: onEnd,
            ),
          ),
      ]),
      if (r.onAir)
        SwitchListTile(
          key: const Key('regie-recitation'),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.regieRecitation),
          subtitle: Text(l10n.regieRecitationHint),
          value: r.recitationActive,
          onChanged: onRecitation,
        ),
    ]);
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, this.count});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: NafarSpacing.section, bottom: NafarSpacing.xs),
        child: Text(count == null ? title : '$title · $count', style: Theme.of(context).textTheme.titleMedium),
      );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: NafarColors.textMuted));
}

class _SpeakerTile extends StatelessWidget {
  const _SpeakerTile({required this.speaker, required this.actions});

  final Speaker speaker;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final sp = speaker;
    return ListTile(
      key: Key('regie-speaker-${sp.id}'),
      contentPadding: EdgeInsets.zero,
      leading: InitialsAvatar(sp.displayName, size: 36),
      title: Text(sp.displayName),
      subtitle: Text(<String>[
        if (sp.isSurprise) l10n.surpriseFrom(sp.surpriseFrom),
        if (sp.note.isNotEmpty) sp.note,
        if (sp.region.isNotEmpty) sp.region,
        if (!sp.cameraAllowed) l10n.regieMicOnly,
      ].join(' · ')),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: actions),
    );
  }
}


/// Main stage tools: the co-host, a Surprise from another live, and strong moments.
class _MainStage extends StatelessWidget {
  const _MainStage({required this.state, required this.ctrl});

  final RecitalViewState state;
  final RecitalController ctrl;

  Future<void> _surprise(BuildContext context) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    List<SurpriseCandidate> people;
    try {
      people = await ctrl.surpriseCandidates();
    } on Object {
      people = const <SurpriseCandidate>[];
    }
    if (!context.mounted) return;
    final chosen = await showModalBottomSheet<SurpriseCandidate>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xl, NafarSpacing.gutter, NafarSpacing.lg),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Text(l10n.surpriseTitle, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: NafarSpacing.xs),
            Text(l10n.surpriseHint, style: const TextStyle(color: NafarColors.textMuted, height: 1.4)),
            const SizedBox(height: NafarSpacing.md),
            if (people.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: NafarSpacing.lg),
                child: Text(l10n.surpriseNone, key: const Key('surprise-none')),
              ),
            for (final c in people)
              ListTile(
                key: Key('surprise-candidate-${c.userId}'),
                contentPadding: EdgeInsets.zero,
                leading: InitialsAvatar(c.displayName, size: 40),
                title: Text(c.displayName),
                subtitle: Text(<String>[c.where, if (c.region.isNotEmpty) c.region].join(' · ')),
                trailing: FilledButton(
                  key: Key('surprise-invite-${c.userId}'),
                  onPressed: () => Navigator.of(ctx).pop(c),
                  child: Text(l10n.surpriseInvite),
                ),
              ),
          ]),
        ),
      ),
    );
    if (chosen == null) return;
    await ctrl.surprise(chosen.userId);
    messenger.showSnackBar(SnackBar(content: Text(l10n.surpriseSent)));
  }

  Future<void> _mark(BuildContext context) async {
    final text = await showDialog<String>(context: context, builder: (_) => const _HighlightDialog());
    if (text != null && text.isNotEmpty) await ctrl.markHighlight(text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = state.recital!;
    final cohost = r.cohostName.isEmpty ? l10n.regieCohost : r.cohostName;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      _Section(title: l10n.regieStageTitle),
      if (r.isCohost)
        ListTile(
          key: const Key('regie-you-cohost'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.handshake_outlined, color: NafarColors.primary),
          title: Text(l10n.regieYouCohost),
          trailing: TextButton(
              key: const Key('regie-leave-cohost'), onPressed: ctrl.leaveCohost, child: Text(l10n.regieLeaveCohost)),
        )
      else if (r.canHost)
        ListTile(
          key: const Key('regie-cohost'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.handshake_outlined, color: NafarColors.primary),
          title: Text(l10n.regieCohost),
          subtitle: Text(r.cohostId == null
              ? l10n.regieCohostNone
              : (r.cohostAccepted ? l10n.regieCohostOn(cohost) : l10n.regieCohostPending(cohost))),
          trailing: r.cohostId == null
              ? null
              : TextButton(
                  key: const Key('regie-cohost-remove'),
                  onPressed: ctrl.removeCohost,
                  child: Text(l10n.regieCohostRemove)),
        ),
      if (r.onAir) ...<Widget>[
        const SizedBox(height: NafarSpacing.sm),
        Row(children: <Widget>[
          Expanded(
            child: FilledButton.icon(
              key: const Key('regie-surprise'),
              style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
              icon: const Icon(Icons.auto_awesome),
              label: Text(l10n.surpriseButton),
              onPressed: () => _surprise(context),
            ),
          ),
          const SizedBox(width: NafarSpacing.sm),
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('regie-highlight'),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(l10n.highlightMark),
              onPressed: () => _mark(context),
            ),
          ),
        ]),
      ],
      const SizedBox(height: NafarSpacing.md),
      Text(l10n.highlightsTitle, style: Theme.of(context).textTheme.titleSmall),
      if (!r.keepReplay) _Empty(l10n.highlightsNoReplay),
      if (state.highlights.isEmpty && r.keepReplay) _Empty(l10n.highlightsEmpty),
      for (final h in state.highlights)
        ListTile(
          key: Key('regie-highlight-${h.id}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bookmark, color: NafarBrand.gold),
          title: Text(h.title),
          subtitle: Text('${_clock(h.atS)} · ${switch (h.state) {
            'cut' => l10n.highlightCut,
            'skipped' => l10n.highlightSkipped,
            'failed' => l10n.highlightFailed,
            _ => l10n.highlightMarked,
          }}'),
        ),
    ]);
  }
}

String _clock(int s) {
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}


class _HighlightDialog extends StatefulWidget {
  const _HighlightDialog();

  @override
  State<_HighlightDialog> createState() => _HighlightDialogState();
}

class _HighlightDialogState extends State<_HighlightDialog> {
  late final TextEditingController _title = TextEditingController(text: context.l10n.highlightDefault);

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.highlightPrompt),
      content: TextField(key: const Key('highlight-title'), controller: _title, autofocus: true, maxLength: 160),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
            key: const Key('highlight-save'),
            onPressed: () => Navigator.pop(context, _title.text.trim()),
            child: Text(l10n.highlightSave)),
      ],
    );
  }
}
