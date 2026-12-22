import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/on_air.dart';
import '../application/watch_controllers.dart';
import '../data/page_audio.dart';
import 'guest_tile.dart';
import 'live_chat.dart';
import 'live_join.dart';
import 'live_keeper.dart';
import 'live_lights.dart';
import 'live_people.dart';
import 'rtc_view.dart';
import 'share_invite.dart';
import 'watch_widgets.dart';

/// The live in full screen, like TikTok or Twitch: the host's picture fills the phone, guests
/// on stage in tiles, the chat over the picture. For the host (their own camera), a guest
/// (sends their camera and microphone) and everyone inside (picture and sound).
class LiveStageScreen extends ConsumerStatefulWidget {
  const LiveStageScreen({super.key, required this.recitalId});

  final String recitalId;

  /// Opens the stage over everything (works from any screen of the app).
  static Future<void> open(BuildContext context, String recitalId) =>
      Navigator.of(context, rootNavigator: true).push(route(recitalId));

  static Route<void> route(String recitalId) => MaterialPageRoute<void>(
        fullscreenDialog: true,
        settings: RouteSettings(name: 'live-stage:$recitalId'),
        builder: (_) => LiveStageScreen(recitalId: recitalId),
      );

  @override
  ConsumerState<LiveStageScreen> createState() => _LiveStageScreenState();
}

class _LiveStageScreenState extends ConsumerState<LiveStageScreen> {
  final _chat = TextEditingController();
  final _lights = GlobalKey<LiveLightsState>();
  Timer? _tick;
  bool _soundBlocked = false;
  late final StateController<String?> _stageOpen = ref.read(stageOpenProvider.notifier);

  /// Last total of lights seen, and how many of them were mine then.
  int? _seenSparkles;
  int _seenMine = 0;

  RecitalController get _ctrl => ref.read(recitalControllerProvider(widget.recitalId).notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stageOpen.state = widget.recitalId; // no floating picture while the live is on screen
      _watch();
    });
    // The host may start a little later, and a phone can lose the network: try again quietly.
    _tick = Timer.periodic(const Duration(seconds: 4), (_) {
      _watch();
      if (kIsWeb && mounted) {
        final blocked = pageAudioBlocked();
        if (blocked != _soundBlocked) setState(() => _soundBlocked = blocked);
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _chat.dispose();
    final open = _stageOpen;
    final id = widget.recitalId;
    // After this frame: the floating picture appears if this phone is still sending.
    Future<void>.microtask(() {
      if (open.mounted && open.state == id) open.state = null;
    });
    super.dispose();
  }

  /// A tap on the Light button (or a double tap on the picture): my lights rise at once.
  void _sendLight() {
    _lights.currentState?.burst(3, mine: true);
    _ctrl.light();
  }

  /// Lights from the others: the new total minus what this phone sent.
  void _othersLights(Recital? r) {
    final total = r?.sparkles;
    if (total == null) return;
    final mine = _ctrl.myTaps;
    final seen = _seenSparkles;
    _seenSparkles = total;
    final fromOthers = seen == null ? 0 : total - seen - (mine - _seenMine);
    _seenMine = mine;
    if (fromOthers > 0) _lights.currentState?.burst(fromOthers);
  }

  /// The host took me out: say so, and close the live.
  void _removed() {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(context.l10n.takenOutYou)));
    final route = ModalRoute.of(context);
    if (route == null || route.isFirst) return;
    // Any sheet or dialog above the live closes with it.
    Navigator.of(context)
      ..popUntil((x) => x == route)
      ..pop();
  }

  /// The host ends the live for everyone (after a yes), then leaves the screen.
  Future<void> _end() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.liveEnd),
        content: Text(l10n.liveEndConfirm),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.liveKeepGoing)),
          FilledButton(
            key: const Key('live-end-confirm'),
            style: FilledButton.styleFrom(backgroundColor: NafarColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.liveEnd),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // The platform's team may end someone else's live: what this phone sends elsewhere goes on.
    if (ref.read(onAirProvider).sendingTo(widget.recitalId)) await ref.read(onAirProvider.notifier).stop();
    await _ctrl.end();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Navigator.of(context).maybePop();
    messenger?.showSnackBar(SnackBar(content: Text(l10n.liveEndedForAll)));
  }

  bool _hostSendingHere() {
    final air = ref.read(onAirProvider);
    return air.sendingTo(widget.recitalId) && !air.asGuest;
  }

  /// Plays the host's picture and sound, except on the host's own phone (no echo).
  void _watch() {
    if (!mounted) return;
    final s = ref.read(recitalControllerProvider(widget.recitalId));
    final r = s.recital;
    if (r == null || !r.onAir || !r.inside || _hostSendingHere()) return;
    if (!s.playing && !s.starting) unawaited(_ctrl.play());
  }

  void _tapSound() {
    resumePageAudio();
    if (_soundBlocked) setState(() => _soundBlocked = false);
  }

  Future<void> _send() async {
    final body = _chat.text.trim();
    if (body.isEmpty) return;
    if (await _ctrl.sendChat(body)) _chat.clear();
  }

  Future<void> _guestSend(Recital r) async {
    final ingest = await _guestAddress();
    if (ingest == null) return;
    await ref
        .read(onAirProvider.notifier)
        .start(widget.recitalId, camera: ingest.cameraAllowed, asGuest: true, address: () async => ingest.webrtcUrl);
  }

  Future<GuestIngest?> _guestAddress() async {
    try {
      return await _ctrl.guestIngest();
    } on Object catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: WatchErrorText(e)));
      return null;
    }
  }

  Future<void> _leaveStage() async {
    await ref.read(onAirProvider.notifier).stop();
    await _ctrl.stopSpeaking();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final id = widget.recitalId;
    final s = ref.watch(recitalControllerProvider(id));
    final air = ref.watch(onAirProvider);
    ref.listen<RecitalViewState>(recitalControllerProvider(id), (prev, next) {
      syncOnAir(ref, id, next);
      // First load only: after a failure the timer tries again, never in a tight loop.
      if (prev?.recital == null && next.recital != null) _watch();
      if (next.removed && !(prev?.removed ?? false)) _removed();
      if (prev?.recital?.sparkles != next.recital?.sparkles) _othersLights(next.recital);
    });
    final r = s.recital;
    final hostHere = air.sendingTo(id) && !air.asGuest;
    final guestHere = air.sendingTo(id) && air.asGuest;
    final pub = ref.read(onAirProvider.notifier).publisher;
    final MediaStream? main =
        hostHere ? (air.camera ? pub.preview : null) : (s.playing && s.webrtc ? _ctrl.remote : null);
    final messages = s.chat?.messages ?? const <ChatMessage>[];
    final paused = s.chat?.paused ?? false;
    final onStage = s.onStage;
    final iAmOnStage = r?.mySpeakStatus == SpeakStatus.onStage;
    final me = onStage.where((x) => x.isMe).firstOrNull;

    return Scaffold(
      key: const Key('live-stage'),
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _tapSound, // a tap lets Safari play the live sound
        child: Stack(children: <Widget>[
          // The picture, full screen. A double tap on it sends lights, like a heart elsewhere.
          Positioned.fill(
            child: GestureDetector(
              key: const Key('live-picture'),
              onDoubleTap: r != null && r.onAir && !hostHere && !r.canHost && !iAmOnStage ? _sendLight : null,
              child: main != null
                  ? RtcStreamView(main, mirror: hostHere, key: const Key('live-main-video'))
                  : DecoratedBox(
                      decoration: const BoxDecoration(gradient: recitalGradient),
                      child: Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                          InitialsAvatar(r?.hostName ?? '', size: 96),
                          const SizedBox(height: NafarSpacing.md),
                          if (hostHere)
                            const Icon(Icons.graphic_eq, size: 48, color: NafarBrand.gold)
                          else
                            Text(
                                s.removed
                                    ? l10n.takenOutYou
                                    : r != null && !r.open
                                        ? (r.endedByTeam ? l10n.liveEndedByTeam : l10n.recitalEnded)
                                        : (s.starting ? l10n.liveConnecting : l10n.liveWaitingHost),
                                key: const Key('live-waiting'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: NafarColors.onStageMuted)),
                        ]),
                      ),
                    ),
            ),
          ),
          // Shade so the text stays readable over any picture.
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
                    stops: <double>[0, .18, .55, 1],
                  ),
                ),
              ),
            ),
          ),
          // Lights sent by everyone, twinkling over the picture.
          Positioned.fill(child: LiveLights(key: _lights, calm: r?.recitationActive ?? false)),
          SafeArea(
            child: Column(children: <Widget>[
              // Top bar.
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, NafarSpacing.sm, 0),
                child: Row(children: <Widget>[
                  IconButton(
                    key: const Key('live-close'),
                    color: NafarBrand.ivory,
                    tooltip: hostHere || guestHere ? l10n.liveMinimize : null,
                    icon: const Icon(Icons.keyboard_arrow_down, size: 30),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  if (r?.onAir ?? false) const LiveBadge(),
                  const SizedBox(width: NafarSpacing.sm),
                  Expanded(
                    child: Text(r?.title ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w800)),
                  ),
                  if (r != null && !(r.canEnd && r.onAir)) GlassChip(riwayaLabel(r.riwaya)),
                  if (r != null && r.canEnd && r.onAir) ...<Widget>[
                    const SizedBox(width: NafarSpacing.sm),
                    FilledButton.icon(
                      key: const Key('live-end'),
                      style: FilledButton.styleFrom(
                        backgroundColor: NafarColors.danger,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        minimumSize: const Size(0, 38),
                        textStyle: const TextStyle(fontFamily: 'Manrope', fontWeight: FontWeight.w800),
                      ),
                      icon: const Icon(Icons.stop_circle_outlined, size: 20),
                      label: Text(l10n.regieEnd),
                      onPressed: _end,
                    ),
                  ],
                ]),
              ),
              // The lights received so far (like the hearts of TikTok), and the host's Invite button,
              // so that nobody has to leave the picture to bring a guest in.
              if (r != null && r.onAir)
                Padding(
                  padding: const EdgeInsets.fromLTRB(NafarSpacing.md, NafarSpacing.xs, NafarSpacing.sm, 0),
                  child: Row(children: <Widget>[
                    LightCount(s.lightCount ?? 0, calm: r.recitationActive),
                    const Spacer(),
                    if (r.canModerate) LivePeopleChip(recitalId: id),
                    if (r.canHost || r.isCohost) const SizedBox(width: NafarSpacing.sm),
                    if (r.canHost || r.isCohost)
                      TextButton.icon(
                        key: const Key('live-invite'),
                        style: TextButton.styleFrom(
                          foregroundColor: NafarBrand.ivory,
                          backgroundColor: const Color(0x66081A24),
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                        label: Text(l10n.inviteAction),
                        onPressed: () => inviteToRecital(context, ref, r),
                      ),
                  ]),
                ),
              if (r != null && r.canModerate && r.onAir && s.requests.any((x) => x.status == SpeakStatus.pending))
                Padding(
                  padding: const EdgeInsets.only(top: NafarSpacing.sm),
                  child: JoinRequestsChip(
                      recitalId: id, count: s.requests.where((x) => x.status == SpeakStatus.pending).length),
                ),
              if (kIsWeb && _soundBlocked)
                Padding(
                  padding: const EdgeInsets.only(top: NafarSpacing.sm),
                  child: ActionChip(
                    key: const Key('live-tap-sound'),
                    avatar: const Icon(Icons.volume_up, size: 18),
                    label: Text(l10n.liveTapForSound),
                    onPressed: _tapSound,
                  ),
                ),
              if (hostHere || guestHere)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.md, vertical: NafarSpacing.xs),
                  child: Text(air.reconnecting ? l10n.liveReconnecting : l10n.liveStillOnAir,
                      key: Key(air.reconnecting ? 'live-reconnecting' : 'live-still-on-air'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12)),
                ),
              // Guests on stage, at the side.
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.topEnd,
                  child: Padding(
                    padding: const EdgeInsets.all(NafarSpacing.md),
                    child: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                        for (final sp in onStage)
                          Padding(
                            padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
                            child: sp.isMe
                                ? StageTile(
                                    key: Key('live-tile-${sp.id}'),
                                    name: l10n.liveYou,
                                    stream: guestHere && air.camera ? pub.preview : null,
                                    mirror: true,
                                    muted: air.muted || sp.muted,
                                    soundOnly: !sp.showsCamera,
                                  )
                                : GuestTile(sp, recitalId: id, key: Key('live-tile-${sp.id}')),
                          ),
                      ]),
                    ),
                  ),
                ),
              ),
              // Who just came in (the host and moderators).
              if (r != null && r.canModerate && r.onAir) LiveArrivals(recitalId: id),
              // Chat over the picture.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.md),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  // Older comments fade out at the top, like on TikTok.
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[Color(0x00000000), Color(0xFF000000)],
                      stops: <double>[0, 0.22],
                    ).createShader(rect),
                    child: ListView(
                      key: const Key('live-chat'),
                      reverse: true,
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final m in messages.reversed.take(30))
                          Align(alignment: AlignmentDirectional.centerStart, child: LiveChatLine(m)),
                      ],
                    ),
                  ),
                ),
              ),
              if (me != null && me.muted)
                Text(l10n.liveMutedByHost, style: const TextStyle(color: NafarBrand.goldLight, fontSize: 12.5)),
              // Chat field and buttons.
              Padding(
                padding: const EdgeInsets.fromLTRB(NafarSpacing.md, NafarSpacing.sm, NafarSpacing.sm, NafarSpacing.sm),
                child: Row(children: <Widget>[
                  Expanded(
                    child: paused
                        ? Text(l10n.recitalChatPaused,
                            key: const Key('live-chat-paused'), style: const TextStyle(color: NafarBrand.goldLight))
                        : TextField(
                            key: const Key('live-chat-field'),
                            controller: _chat,
                            maxLength: 300,
                            style: const TextStyle(color: NafarBrand.ivory),
                            decoration: InputDecoration(
                              hintText: l10n.recitalChatHint,
                              hintStyle: const TextStyle(color: NafarColors.onStageMuted),
                              counterText: '',
                              isDense: true,
                              filled: true,
                              fillColor: const Color(0x33FAF8F1),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                            ),
                            onSubmitted: (_) => _send(),
                          ),
                  ),
                  if (!paused)
                    IconButton(
                        key: const Key('live-chat-send'),
                        tooltip: l10n.watchSend,
                        icon: const Icon(Icons.send, color: NafarBrand.gold),
                        onPressed: _send),
                  if (hostHere || guestHere)
                    IconButton.filledTonal(
                      key: const Key('live-mute'),
                      tooltip: l10n.liveMuted,
                      icon: Icon(air.muted ? Icons.mic_off : Icons.mic),
                      // A guest the host muted cannot turn the microphone back on.
                      onPressed: guestHere && (me?.muted ?? false)
                          ? null
                          : () => ref.read(onAirProvider.notifier).setMuted(!air.muted),
                    ),
                  if (!hostHere && !iAmOnStage && r != null && r.onAir && !r.canHost) ...<Widget>[
                    JoinButton(recital: r),
                    const SizedBox(width: 4),
                  ],
                  if (!hostHere && !iAmOnStage && r != null && r.onAir && !r.canHost)
                    LightButton(onTap: _sendLight, lit: r.litByMe),
                ]),
              ),
              // The host invites me on stage while I am watching: answer here, over the picture.
              if (r != null && r.onAir && r.mySpeakStatus == SpeakStatus.invited)
                _StageInvite(
                  host: r.hostName,
                  onAccept: _ctrl.acceptInvitation,
                  onAcceptChild: () => _ctrl.acceptInvitation(forMinor: true),
                  onDecline: _ctrl.stopSpeaking,
                ),
              if (iAmOnStage && r != null && r.onAir)
                Padding(
                  padding: const EdgeInsets.fromLTRB(NafarSpacing.md, 0, NafarSpacing.md, NafarSpacing.sm),
                  child: Row(children: <Widget>[
                    if (!guestHere)
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('live-guest-send'),
                          style: FilledButton.styleFrom(
                              backgroundColor: NafarBrand.gold, foregroundColor: NafarColors.stage),
                          icon: Icon((me?.showsCamera ?? true) ? Icons.videocam : Icons.mic),
                          label: Text((me?.showsCamera ?? true) ? l10n.liveGuestSend : l10n.liveGuestSendSound),
                          onPressed: air.busy || r.simulated ? null : () => _guestSend(r),
                        ),
                      ),
                    if (!guestHere) const SizedBox(width: NafarSpacing.sm),
                    OutlinedButton(
                      key: const Key('live-guest-leave'),
                      style: OutlinedButton.styleFrom(foregroundColor: NafarBrand.ivory),
                      onPressed: _leaveStage,
                      child: Text(l10n.recitalLeaveStage),
                    ),
                  ]),
                ),
              if (air.error != null && air.recitalId == id) WatchErrorText(air.error!, onDark: true),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// The host's invitation to come on stage, over the live.
class _StageInvite extends StatelessWidget {
  const _StageInvite({
    required this.host,
    required this.onAccept,
    required this.onAcceptChild,
    required this.onDecline,
  });

  final String host;
  final VoidCallback onAccept;
  final VoidCallback onAcceptChild;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      key: const Key('live-stage-invite'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(NafarSpacing.md, 0, NafarSpacing.md, NafarSpacing.sm),
      padding: const EdgeInsets.all(NafarSpacing.md),
      decoration: BoxDecoration(
        color: const Color(0xCC081A24),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: NafarBrand.gold),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: <Widget>[
        Text(l10n.stageInviteTitle(host),
            style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w800)),
        const SizedBox(height: NafarSpacing.sm),
        Wrap(spacing: NafarSpacing.sm, children: <Widget>[
          FilledButton(
            key: const Key('live-stage-accept'),
            style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarColors.stage),
            onPressed: onAccept,
            child: Text(l10n.recitalAcceptInvite),
          ),
          TextButton(
            key: const Key('live-stage-accept-child'),
            style: TextButton.styleFrom(foregroundColor: NafarBrand.ivory),
            onPressed: onAcceptChild,
            child: Text(l10n.stageInviteChild),
          ),
          TextButton(
            key: const Key('live-stage-decline'),
            style: TextButton.styleFrom(foregroundColor: NafarColors.onStageMuted),
            onPressed: onDecline,
            child: Text(l10n.cohostDecline),
          ),
        ]),
      ]),
    );
  }
}
