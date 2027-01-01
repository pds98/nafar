import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/data/auth_repository.dart';
import '../../settings/presentation/block.dart';
import '../../onboarding/night_sky.dart';
import '../../../core/widgets/simulated_badge.dart';
import '../../notifications/presentation/remind_button.dart';
import '../application/on_air.dart';
import '../application/watch_controllers.dart';
import '../data/page_audio.dart';
import 'contest.dart';
import 'live_chat.dart';
import 'live_stage_screen.dart';
import 'quick_profile.dart';
import 'rtc_view.dart';
import 'share_invite.dart';
import 'watch_widgets.dart';

/// A live recital for the audience, like a calm Twitch: the stage, the silent
/// Light, asking for the floor, and a chat that waits during the recitation.
class RecitalScreen extends ConsumerStatefulWidget {
  const RecitalScreen({super.key, required this.recitalId, this.enter = true});

  final String recitalId;

  /// On air: straight into the live (a place is taken on the way), nothing to press.
  final bool enter;

  @override
  ConsumerState<RecitalScreen> createState() => _RecitalScreenState();
}

class _RecitalScreenState extends ConsumerState<RecitalScreen> {
  final _chat = TextEditingController();

  late final StateController<String?> _open = ref.read(recitalOpenProvider.notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open.state = widget.recitalId;
    });
  }

  bool _asked = false; // a place, once
  late bool _entered = !widget.enter;

  /// Someone who opens a live on air wants to see it: in at once, and back to the list after.
  void _enter(RecitalViewState s) {
    final r = s.recital;
    if (_entered || r == null || !r.onAir || r.canHost || s.removed) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return; // the control room is open above
    if (r.cohostInvitedMe || (r.mySpeakStatus == SpeakStatus.invited && !r.inside)) return; // answer first
    if (!r.inside) {
      if (r.mySeat == null && !_asked) {
        _asked = true;
        unawaited(ref.read(recitalControllerProvider(widget.recitalId).notifier).join());
      }
      return; // waiting for a place: in as soon as there is one
    }
    _entered = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_openLive()));
  }

  Future<void> _openLive() async {
    if (!mounted) return;
    resumePageAudio();
    await LiveStageScreen.open(context, widget.recitalId);
    if (!mounted) return;
    final s = ref.read(recitalControllerProvider(widget.recitalId));
    final r = s.recital;
    // Over, or taken out: this page says so. A moderator finds the control room here.
    if (r == null || !r.onAir || s.removed || r.canModerate) return;
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  /// Runs [act]; the first time someone writes or speaks, asks their name on the spot, then goes on.
  Future<void> _asMember(Future<void> Function() act) async {
    await act();
    if (!mounted || !needsProfile(ref.read(recitalControllerProvider(widget.recitalId)).error)) return;
    if (await showQuickProfile(context) && mounted) await act();
  }

  @override
  void dispose() {
    final open = _open;
    final id = widget.recitalId;
    Future<void>.microtask(() {
      if (open.mounted && open.state == id) open.state = null;
    });
    _chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(recitalControllerProvider(widget.recitalId));
    final ctrl = ref.read(recitalControllerProvider(widget.recitalId).notifier);
    ref.listen<RecitalViewState>(recitalControllerProvider(widget.recitalId), (_, next) => _enter(next));
    final r = s.recital;
    return Scaffold(
      backgroundColor: NafarColors.stage,
      appBar: AppBar(
        backgroundColor: NafarColors.stage,
        foregroundColor: NafarBrand.ivory,
        title: Text(r?.hostName ?? ''),
        actions: <Widget>[
          const HomeButton(),
          if (r != null && r.open && (r.canHost || r.isCohost))
            IconButton(
              key: const Key('recital-invite'),
              tooltip: l10n.inviteAction,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              onPressed: () => inviteToRecital(context, ref, r),
            ),
          if (r != null && r.status != RecitalStatus.cancelled)
            IconButton(
              key: const Key('recital-share'),
              tooltip: l10n.shareAction,
              icon: const Icon(Icons.ios_share),
              onPressed: () => shareRecital(context, r),
            ),
          if (r != null && r.canModerate)
            TextButton.icon(
              key: const Key('recital-open-regie'),
              style: TextButton.styleFrom(foregroundColor: NafarBrand.gold),
              icon: const Icon(Icons.tune),
              label: Text(l10n.recitalOpenRegie),
              onPressed: () => context.push(Routes.watchRegie(widget.recitalId)),
            ),
        ],
      ),
      body: r == null
          ? Center(
              child: s.removed
                  ? Padding(
                      padding: const EdgeInsets.all(NafarSpacing.gutter),
                      child: Text(l10n.takenOutYou,
                          key: const Key('recital-taken-out'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: NafarBrand.ivory, fontSize: 16)),
                    )
                  : s.error != null
                  ? WatchErrorText(s.error!, onDark: true)
                  : const CircularProgressIndicator(color: NafarBrand.gold))
          : ListView(
              padding: const EdgeInsets.only(bottom: NafarSpacing.xxl),
              children: <Widget>[
                if (r.onAir && (r.inside || r.canModerate))
                  ContestBanner(widget.recitalId, staff: r.canModerate),
                _Stage(
                    recital: r,
                    playing: s.playing,
                    starting: s.starting,
                    // Listening opens the live in full screen (picture, guests, chat).
                    onPlay: () {
                      resumePageAudio();
                      if (!s.playing) unawaited(ctrl.play());
                      unawaited(LiveStageScreen.open(context, widget.recitalId));
                    },
                    onStop: ctrl.stop,
                    onStage: s.onStage,
                    video: s.playing && s.webrtc ? ctrl.remote : null),
                Padding(
                  padding: const EdgeInsets.all(NafarSpacing.gutter),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                    Row(children: <Widget>[
                      InkWell(
                          onTap: () => context.push(Routes.watchCreator(r.hostId)),
                          child: InitialsAvatar(r.hostName, size: 42)),
                      const SizedBox(width: NafarSpacing.md),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                          Text(r.title,
                              style:
                                  const TextStyle(color: NafarBrand.ivory, fontSize: 16, fontWeight: FontWeight.w800)),
                          Text(
                              r.cohostAccepted && r.cohostName.isNotEmpty
                                  ? l10n.recitalHostedWith(r.hostName, r.cohostName)
                                  : l10n.recitalHostedBy(r.hostName),
                              key: const Key('recital-hosts'),
                              style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12.5)),
                        ]),
                      ),
                    ]),
                    const SizedBox(height: NafarSpacing.md),
                    PlacesBar(r),
                    if (s.error != null) WatchErrorText(s.error!, onDark: true),
                    const SizedBox(height: NafarSpacing.lg),
                    if (r.status == RecitalStatus.scheduled) ...<Widget>[
                      RemindButton(kind: 'recital', id: r.id, onDark: true),
                      const SizedBox(height: NafarSpacing.md),
                    ],
                    ..._body(context, s, ctrl, r),
                  ]),
                ),
              ],
            ),
    );
  }

  List<Widget> _body(BuildContext context, RecitalViewState s, RecitalController ctrl, Recital r) {
    final l10n = context.l10n;
    final myId = ref.watch(myIdProvider).valueOrNull;
    if (!r.open) {
      return <Widget>[
        Text(l10n.recitalEnded, style: const TextStyle(color: NafarColors.onStageMuted)),
        if (r.replayClipId != null) ...<Widget>[
          const SizedBox(height: NafarSpacing.md),
          FilledButton.icon(
            key: const Key('recital-replay'),
            style: _gold,
            icon: const Icon(Icons.replay),
            label: Text(l10n.replayWatch),
            onPressed: () => context.push(Routes.watchClip(r.replayClipId!)),
          ),
        ],
      ];
    }
    final invite = _invitation(context, ctrl, r);
    if (invite != null && !r.inside) return <Widget>[invite];
    if (!r.canModerate && r.mySeat == null) {
      return <Widget>[
        if (r.status == RecitalStatus.scheduled)
          Text(l10n.recitalStartsAt(Fmt.shortDateTime(context, r.scheduledAt)),
              style: const TextStyle(color: NafarColors.onStageMuted)),
        const SizedBox(height: NafarSpacing.md),
        FilledButton(
          key: const Key('recital-join'),
          style: _gold,
          onPressed: () => ctrl.join(),
          child: Text(l10n.recitalTakePlace),
        ),
      ];
    }
    if (r.mySeat == SeatState.waiting) {
      return <Widget>[
        _Card(child: Text(l10n.recitalWaiting, style: const TextStyle(color: NafarBrand.ivory, height: 1.45))),
        TextButton(onPressed: ctrl.leave, child: Text(l10n.recitalLeave)),
      ];
    }
    final paused = s.chat?.paused ?? r.recitationActive;
    return <Widget>[
      if (invite != null) invite,
      if (r.recitationActive)
        _Card(
          key: const Key('recital-recitation'),
          child: Row(children: <Widget>[
            const Icon(Icons.wb_sunny_outlined, color: NafarBrand.gold),
            const SizedBox(width: NafarSpacing.md),
            Expanded(
              child: Text.rich(
                  TextSpan(children: <InlineSpan>[
                    TextSpan(
                        text: '${l10n.recitalRecitationOn}. ', style: const TextStyle(fontWeight: FontWeight.w800)),
                    TextSpan(text: l10n.recitalRecitationHint),
                  ]),
                  style: const TextStyle(color: NafarBrand.ivory, height: 1.4)),
            ),
          ]),
        ),
      if (r.onAir)
        Row(children: <Widget>[
          Expanded(
            child: FilledButton.icon(
              key: const Key('recital-light'),
              style: _gold,
              icon: Icon(r.litByMe ? Icons.star : Icons.star_border),
              label: Text(r.litByMe ? l10n.recitalLit : l10n.recitalLight),
              onPressed: r.litByMe ? null : ctrl.light,
            ),
          ),
          const SizedBox(width: NafarSpacing.sm),
          Expanded(child: _speakButton(context, ctrl, r)),
        ])
      else
        _speakButton(context, ctrl, r),
      if (r.lights != null && r.lights! > 0) ...<Widget>[
        const SizedBox(height: NafarSpacing.md),
        // Silent: no sound, no counter race; still while the recitation is on.
        LightsConstellation(count: r.lights!, mine: r.litByMe, still: r.recitationActive, height: 120),
        Text(
          r.litByMe
              ? '${l10n.lightsConstellation(r.lights!)} · ${l10n.lightsYours}'
              : l10n.lightsConstellation(r.lights!),
          style: const TextStyle(color: NafarColors.onStageMuted),
        ),
      ],
      const SizedBox(height: NafarSpacing.xl),
      Text(l10n.recitalChat, style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w800)),
      const SizedBox(height: NafarSpacing.sm),
      _Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          if ((s.chat?.messages ?? const <ChatMessage>[]).isEmpty)
            Text(l10n.recitalChatEmpty, style: const TextStyle(color: NafarColors.onStageMuted)),
          for (final m in s.chat?.messages ?? const <ChatMessage>[])
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: LiveChatLine(m,
                  onDelete: m.canDelete ? () => ctrl.deleteChat(m.id) : null,
                  onPerson: myId == null || m.userId == myId
                      ? null
                      : () async {
                          if (await confirmBlock(context, ref, m.userId, m.displayName)) await ctrl.refresh();
                        }),
            ),
          const SizedBox(height: NafarSpacing.sm),
          if (paused)
            Text(l10n.recitalChatPaused,
                key: const Key('recital-chat-paused'), style: const TextStyle(color: NafarBrand.goldLight))
          else
            Row(children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('recital-chat-field'),
                  controller: _chat,
                  maxLength: 300,
                  style: const TextStyle(color: NafarBrand.ivory),
                  decoration: InputDecoration(
                    hintText:
                        (s.chat?.slowModeS ?? 0) > 0 ? l10n.recitalSlowMode(s.chat!.slowModeS) : l10n.recitalChatHint,
                    hintStyle: const TextStyle(color: NafarColors.onStageMuted),
                    counterText: '',
                    filled: true,
                    fillColor: NafarColors.stage,
                  ),
                  onSubmitted: (_) => _send(ctrl),
                ),
              ),
              IconButton(
                  tooltip: l10n.watchSend,
                  icon: const Icon(Icons.send, color: NafarBrand.gold),
                  onPressed: () => _send(ctrl)),
            ]),
        ]),
      ),
      const SizedBox(height: NafarSpacing.lg),
      if (!r.canModerate) TextButton(onPressed: ctrl.leave, child: Text(l10n.recitalLeave)),
    ];
  }

  Future<void> _send(RecitalController ctrl) async {
    final body = _chat.text.trim();
    if (body.isEmpty) return;
    await _asMember(() async {
      if (await ctrl.sendChat(body) && mounted) _chat.clear();
    });
  }

  Widget _speakButton(BuildContext context, RecitalController ctrl, Recital r) {
    final l10n = context.l10n;
    final outline = OutlinedButton.styleFrom(
        foregroundColor: NafarBrand.ivory,
        side: const BorderSide(color: Color(0x40EEF2EC), width: 1.5),
        minimumSize: const Size(0, 48));
    return switch (r.mySpeakStatus) {
      SpeakStatus.onStage => OutlinedButton(
          key: const Key('recital-leave-stage'),
          style: outline,
          onPressed: ctrl.stopSpeaking,
          child: Text(l10n.recitalLeaveStage)),
      SpeakStatus.pending => OutlinedButton(
          key: const Key('recital-cancel-ask'),
          style: outline,
          onPressed: ctrl.stopSpeaking,
          child: Text(l10n.recitalAskSent)),
      SpeakStatus.invited => const SizedBox.shrink(), // the invitation card above answers it
      _ => r.speakPolicy == SpeakPolicy.request && !r.canHost
          ? OutlinedButton(
              key: const Key('recital-ask'),
              style: outline,
              onPressed: () => _ask(context, ctrl),
              child: Text(l10n.recitalAskSpeak))
          : const SizedBox.shrink(),
    };
  }

  /// An invitation waiting for my answer: to co-host, or to the stage (a Surprise or not).
  Widget? _invitation(BuildContext context, RecitalController ctrl, Recital r) {
    final l10n = context.l10n;
    final outline = OutlinedButton.styleFrom(
        foregroundColor: NafarBrand.ivory, side: const BorderSide(color: Color(0x40EEF2EC), width: 1.5));
    if (r.cohostInvitedMe) {
      return _InviteCard(
        key: const Key('recital-cohost-invite'),
        title: l10n.cohostInviteTitle,
        body: l10n.cohostInviteBody(r.hostName),
        actions: <Widget>[
          FilledButton(
              key: const Key('recital-cohost-accept'),
              style: _gold,
              onPressed: () => _asMember(ctrl.acceptCohost),
              child: Text(l10n.cohostAccept)),
          OutlinedButton(
              key: const Key('recital-cohost-decline'),
              style: outline,
              onPressed: ctrl.leaveCohost,
              child: Text(l10n.cohostDecline)),
        ],
      );
    }
    if (r.mySpeakStatus != SpeakStatus.invited || !r.open) return null;
    final from = r.mySurpriseFrom;
    final note = r.myInviteNote;
    return _InviteCard(
      key: const Key('recital-stage-invite'),
      surprise: from.isNotEmpty,
      title: r.contestInvite ? l10n.contestInviteTitle(r.hostName) : l10n.stageInviteTitle(r.hostName),
      body: <String>[
        if (from.isNotEmpty) l10n.surpriseFrom(from),
        if (r.contestInvite) l10n.contestInviteBody else if (note.isNotEmpty) '« $note »',
      ].join('\n'),
      hint: r.contestInvite ? null : l10n.stageInviteChildHint,
      actions: <Widget>[
        FilledButton(
            key: const Key('recital-accept-invite'),
            style: _gold,
            onPressed: () => _acceptStage(ctrl),
            child: Text(l10n.recitalAcceptInvite)),
        if (!r.contestInvite)
          OutlinedButton(
              key: const Key('recital-accept-child'),
              style: outline,
              onPressed: () => _acceptStage(ctrl, forMinor: true),
              child: Text(l10n.stageInviteChild)),
        TextButton(
            key: const Key('recital-decline-invite'),
            onPressed: ctrl.stopSpeaking,
            child: Text(l10n.cohostDecline, style: const TextStyle(color: NafarColors.onStageMuted))),
      ],
    );
  }

  /// On stage: straight to the live, where the button to turn on the camera and microphone is.
  Future<void> _acceptStage(RecitalController ctrl, {bool forMinor = false}) async {
    resumePageAudio();
    await _asMember(() => ctrl.acceptInvitation(forMinor: forMinor));
    if (!mounted) return;
    final r = ref.read(recitalControllerProvider(widget.recitalId)).recital;
    if (r != null && r.onAir && r.mySpeakStatus == SpeakStatus.onStage) {
      await LiveStageScreen.open(context, widget.recitalId);
    }
  }

  Future<void> _ask(BuildContext context, RecitalController ctrl) async {
    final l10n = context.l10n;
    final note = TextEditingController();
    var child = false;
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xl, NafarSpacing.gutter,
              MediaQuery.of(ctx).viewInsets.bottom + NafarSpacing.xl),
          child:
              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Text(l10n.recitalAskSpeak, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: NafarSpacing.md),
            TextField(
                key: const Key('recital-ask-note'),
                controller: note,
                maxLength: 200,
                decoration: InputDecoration(labelText: l10n.recitalAskNote)),
            CheckboxListTile(
              key: const Key('recital-ask-child'),
              contentPadding: EdgeInsets.zero,
              value: child,
              onChanged: (v) => set(() => child = v ?? false),
              title: Text(l10n.recitalForChild),
            ),
            const SizedBox(height: NafarSpacing.md),
            FilledButton(
                key: const Key('recital-ask-send'),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.watchSend)),
          ]),
        ),
      ),
    );
    if (go == true) await _asMember(() => ctrl.askToSpeak(note: note.text.trim(), forMinor: child));
    note.dispose();
  }
}

final _gold = FilledButton.styleFrom(
    backgroundColor: NafarBrand.gold,
    foregroundColor: NafarBrand.navy,
    minimumSize: const Size(0, 48),
    textStyle: const TextStyle(fontWeight: FontWeight.w800));

/// A warm card for an invitation; a gold halo for a Surprise.
class _InviteCard extends StatelessWidget {
  const _InviteCard({
    super.key,
    required this.title,
    required this.body,
    required this.actions,
    this.hint,
    this.surprise = false,
  });

  final String title;
  final String body;
  final String? hint;
  final List<Widget> actions;
  final bool surprise;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: NafarMotion.of(context, const Duration(milliseconds: 700)),
        curve: Curves.easeOutCubic,
        builder: (_, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: child),
        ),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: NafarSpacing.md),
          padding: const EdgeInsets.all(NafarSpacing.lg),
          decoration: BoxDecoration(
            color: NafarColors.stageSurface,
            borderRadius: BorderRadius.circular(NafarRadius.card),
            border: Border.all(color: NafarBrand.gold.withValues(alpha: surprise ? 0.9 : 0.4), width: 1.5),
            boxShadow: surprise
                ? <BoxShadow>[BoxShadow(color: NafarBrand.gold.withValues(alpha: 0.25), blurRadius: 24)]
                : null,
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Row(children: <Widget>[
              Icon(surprise ? Icons.auto_awesome : Icons.mic_none, color: NafarBrand.gold),
              const SizedBox(width: NafarSpacing.sm),
              Expanded(
                child: Text(title,
                    style: const TextStyle(color: NafarBrand.ivory, fontSize: 16, fontWeight: FontWeight.w800)),
              ),
            ]),
            if (body.isNotEmpty) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(body, style: const TextStyle(color: NafarBrand.ivory, height: 1.45)),
            ],
            if (hint != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(hint!, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12.5, height: 1.4)),
            ],
            const SizedBox(height: NafarSpacing.md),
            Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.sm, children: actions),
          ]),
        ),
      );
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: NafarSpacing.md),
        padding: const EdgeInsets.all(NafarSpacing.lg),
        decoration:
            BoxDecoration(color: NafarColors.stageSurface, borderRadius: BorderRadius.circular(NafarRadius.card)),
        child: child,
      );
}

/// The stage: who is on it, and the sound. Streaming is simulated in the
/// pilot: the sound is a test tone, never a voice.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.recital,
    required this.playing,
    required this.starting,
    required this.onPlay,
    required this.onStop,
    required this.onStage,
    this.video,
  });

  /// The host's camera (sent from their phone), when playing.
  final MediaStream? video;
  final Recital recital;
  final bool playing;
  final bool starting;
  final VoidCallback onPlay;
  final VoidCallback onStop;
  final List<Speaker> onStage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = recital;
    final video = this.video;
    return Container(
      height: video != null ? 300 : 230,
      decoration: const BoxDecoration(gradient: recitalGradient),
      padding: EdgeInsets.all(video != null ? 0 : NafarSpacing.md),
      child: Stack(children: <Widget>[
        if (video != null)
          Positioned.fill(
              child: GestureDetector(onTap: onPlay, child: RtcStreamView(video, key: const Key('recital-video')))),
        if (video != null)
          Positioned(
            left: NafarSpacing.md,
            right: NafarSpacing.md,
            bottom: NafarSpacing.md,
            child: Row(children: <Widget>[
              if (r.onAir) const LiveBadge(),
              const Spacer(),
              IconButton.filledTonal(
                key: const Key('recital-fullscreen'),
                onPressed: onPlay,
                icon: const Icon(Icons.fullscreen),
              ),
              const SizedBox(width: NafarSpacing.sm),
              IconButton.filledTonal(
                key: const Key('recital-listen'),
                onPressed: onStop,
                icon: const Icon(Icons.stop),
              ),
            ]),
          )
        else ...<Widget>[
          Row(children: <Widget>[
            if (r.onAir) const LiveBadge(),
            const SizedBox(width: 6),
            if (r.recitationActive) GlassChip(l10n.recitalRecitationOn),
            const Spacer(),
            GlassChip(riwayaLabel(r.riwaya)),
          ]),
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Wrap(spacing: 10, alignment: WrapAlignment.center, children: <Widget>[
                InitialsAvatar(r.hostName, size: 64),
                for (final sp in onStage.take(4))
                  Stack(clipBehavior: Clip.none, children: <Widget>[
                    InitialsAvatar(sp.displayName, size: 64, ring: sp.isSurprise),
                    if (sp.muted || sp.forMinor)
                      Positioned(
                        right: -4,
                        bottom: -4,
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: NafarColors.stage,
                          child: Icon(sp.muted ? Icons.mic_off : Icons.videocam_off,
                              size: 14, color: NafarBrand.goldLight),
                        ),
                      ),
                  ]),
              ]),
              if (onStage.any((x) => x.isSurprise)) ...<Widget>[
                const SizedBox(height: NafarSpacing.sm),
                GlassChip(l10n.surpriseFrom(onStage.firstWhere((x) => x.isSurprise).surpriseFrom),
                    icon: Icons.auto_awesome, key: const Key('recital-surprise-on-stage')),
              ],
              const SizedBox(height: NafarSpacing.md),
              if (r.onAir && r.inside)
                FilledButton.icon(
                  key: const Key('recital-listen'),
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0x33FAF8F1), foregroundColor: NafarBrand.ivory),
                  icon: const Icon(Icons.fullscreen),
                  label: Text(l10n.liveFullScreen),
                  onPressed: starting ? null : onPlay,
                ),
              if (r.onAir && r.inside && playing)
                TextButton.icon(
                  key: const Key('recital-stop'),
                  style: TextButton.styleFrom(foregroundColor: NafarColors.onStageMuted),
                  icon: const Icon(Icons.stop),
                  label: Text(l10n.recitalStop),
                  onPressed: onStop,
                ),
            ]),
          ),
          if (r.simulated && r.onAir) const Align(alignment: Alignment.bottomLeft, child: SimulatedBadge(onDark: true)),
        ],
      ]),
    );
  }
}
