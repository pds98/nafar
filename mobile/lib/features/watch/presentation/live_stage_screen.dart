import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/data/auth_repository.dart';
import '../../settings/presentation/block.dart';
import '../application/on_air.dart';
import '../application/watch_controllers.dart';
import '../data/page_audio.dart';
import 'contest.dart';
import 'guest_tile.dart';
import 'live_chat.dart';
import 'live_controls.dart';
import 'live_join.dart';
import 'live_keeper.dart';
import 'live_lights.dart';
import 'live_people.dart';
import 'quick_profile.dart';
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
  Timer? _hintTimer;
  bool _hint = true; // "tap the screen to send lights", for a few seconds
  bool _soundBlocked = false;
  bool _tookBack = false; // I cancelled my own request: not a refusal
  late final StateController<String?> _stageOpen = ref.read(stageOpenProvider.notifier);

  /// Last total of lights seen, and how many of them were mine then.
  int? _seenSparkles;
  int _seenMine = 0;

  GoRouter? _router;

  RecitalController get _ctrl => ref.read(recitalControllerProvider(widget.recitalId).notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stageOpen.state = widget.recitalId; // no floating picture while the live is on screen
      _watch();
    });
    _hintTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) setState(() => _hint = false);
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (router == _router) return;
    _router?.routeInformationProvider.removeListener(_movedAway);
    _router = router?..routeInformationProvider.addListener(_movedAway);
  }

  /// The browser's (or the phone's) "back" changed the page under the live: the live is not one of
  /// the router's pages, so it closes here, or it would stay on screen as if "back" did nothing.
  void _movedAway() {
    if (mounted) _close();
  }

  /// Closes the live, with any sheet or dialog above it.
  void _close() {
    final route = ModalRoute.of(context);
    if (route == null || route.isFirst || !route.isActive) return;
    Navigator.of(context)
      ..popUntil((x) => x == route)
      ..pop();
  }

  /// The arrow at the top. On the host's phone the live goes on in the small floating picture, and
  /// they are back in a tab with the bottom bar, never in the control room they started from.
  void _minimize() {
    final router = _router;
    if (router == null || !_hostSendingHere()) {
      Navigator.of(context).maybePop();
      return;
    }
    final under = router.routerDelegate.currentConfiguration.last.matchedLocation;
    _close();
    if (under.startsWith(Routes.watchRecital(widget.recitalId))) router.go(Routes.home);
  }

  void _openRegie() {
    final router = _router;
    _close();
    router?.go(Routes.watchRegie(widget.recitalId));
  }

  @override
  void dispose() {
    _router?.routeInformationProvider.removeListener(_movedAway);
    _tick?.cancel();
    _hintTimer?.cancel();
    _chat.dispose();
    final open = _stageOpen;
    final id = widget.recitalId;
    // After this frame: the floating picture appears if this phone is still sending.
    Future<void>.microtask(() {
      if (open.mounted && open.state == id) open.state = null;
    });
    super.dispose();
  }

  /// Like on TikTok: each tap on the screen makes lights rise from under the finger, at once.
  void _sendLight([Offset? at]) {
    _lights.currentState?.burst(3, mine: true, at: at);
    _ctrl.light();
    if (_hint) setState(() => _hint = false);
  }

  /// A tap anywhere that is not a button. While writing, it only closes the keyboard.
  void _tapScreen(Offset at, {required bool lights}) {
    _tapSound(); // a tap lets Safari play the live sound
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.widget is EditableText) {
      focus!.unfocus();
      return;
    }
    if (lights) _sendLight(at);
  }

  /// Runs [act]; the first time someone writes or speaks, asks their name on the spot, then goes on.
  Future<void> _asMember(Future<void> Function() act) async {
    Object? error() => ref.read(recitalControllerProvider(widget.recitalId)).error;
    await act();
    if (!mounted) return;
    if (needsProfile(error())) {
      if (!await showQuickProfile(context) || !mounted) return;
      await act();
      if (!mounted) return;
    }
    final e = error();
    if (e != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(watchError(context, e))));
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
    _close();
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
    await _asMember(() async {
      if (await _ctrl.sendChat(body) && mounted) _chat.clear();
    });
  }

  Future<void> _accept({bool forMinor = false}) => _asMember(() => _ctrl.acceptInvitation(forMinor: forMinor));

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
      if (prev?.recital?.mySpeakStatus == SpeakStatus.pending && next.recital != null) {
        if (next.recital!.mySpeakStatus == null && next.recital!.onAir && !_tookBack) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.liveJoinRefused)));
        }
        if (next.recital!.mySpeakStatus != SpeakStatus.pending) _tookBack = false;
      }
      if (prev?.recital?.sparkles != next.recital?.sparkles) _othersLights(next.recital);
    });
    final r = s.recital;
    final hostHere = air.sendingTo(id) && !air.asGuest;
    final guestHere = air.sendingTo(id) && air.asGuest;
    final pub = ref.read(onAirProvider.notifier).publisher;
    final remote = s.playing && s.webrtc ? _ctrl.remote : null;
    // The host's name when their camera is off, never a black or frozen picture.
    final hostSeen = remote != null && (r?.hostCamera ?? true) && remote.getVideoTracks().isNotEmpty;
    final MediaStream? main = hostHere ? (air.camera ? pub.preview : null) : (hostSeen ? remote : null);
    final messages = s.chat?.messages ?? const <ChatMessage>[];
    final myId = ref.watch(myIdProvider).valueOrNull;
    final paused = s.chat?.paused ?? false;
    final onStage = s.onStage;
    final iAmOnStage = r?.mySpeakStatus == SpeakStatus.onStage;
    final me = onStage.where((x) => x.isMe).firstOrNull;
    final sendsLights = r != null && r.onAir && r.inside && !hostHere && !r.canHost;
    final myControls = r != null && r.onAir && (iAmOnStage || (r.canHost && r.fromPhone));
    void flip() => unawaited(ref.read(onAirProvider.notifier).flipCamera());

    return Scaffold(
      key: const Key('live-stage'),
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: GestureDetector(
        key: const Key('live-tap'),
        behavior: HitTestBehavior.translucent,
        onTapUp: (d) => _tapScreen(d.localPosition, lights: sendsLights),
        child: Stack(children: <Widget>[
          // The picture, full screen. A double tap on my own picture turns the camera round.
          if (sendsLights)
            Positioned.fill(
              child: Semantics(button: true, label: l10n.liveSendLight, onTap: _sendLight, child: const SizedBox()),
            ),
          Positioned.fill(
            child: GestureDetector(
              key: const Key('live-picture'),
              onDoubleTap: hostHere && air.camera ? flip : null,
              child: main != null
                  ? RtcStreamView(main, mirror: hostHere && air.front, key: const Key('live-main-video'))
                  : DecoratedBox(
                      decoration: const BoxDecoration(gradient: recitalGradient),
                      child: Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                          InitialsAvatar(r?.hostName ?? '', size: 96),
                          const SizedBox(height: NafarSpacing.md),
                          if (hostHere || remote != null)
                            Icon((hostHere ? air.muted : !(r?.hostMic ?? true)) ? Icons.mic_off : Icons.graphic_eq,
                                key: const Key('live-sound-only'), size: 48, color: NafarBrand.gold)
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
                    onPressed: _minimize,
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
              if (r != null && r.onAir && (r.inside || r.canModerate))
                ContestBanner(id, staff: r.canModerate),
              // The lights received so far (like the hearts of TikTok), and the host's Invite button,
              // so that nobody has to leave the picture to bring a guest in.
              if (r != null && r.onAir)
                Padding(
                  padding: const EdgeInsets.fromLTRB(NafarSpacing.md, NafarSpacing.xs, NafarSpacing.sm, 0),
                  child: Row(children: <Widget>[
                    LightCount(s.lightCount ?? 0, calm: r.recitationActive),
                    const SizedBox(width: NafarSpacing.sm),
                    if (r.canModerate)
                      LivePeopleChip(recitalId: id)
                    else if (r.online != null)
                      LiveOnlineCount(r.online!),
                    const Spacer(),
                    if (!r.canHost && !r.isCohost)
                      IconButton(
                        key: const Key('live-share'),
                        tooltip: l10n.shareAction,
                        color: NafarBrand.ivory,
                        icon: const Icon(Icons.ios_share, size: 20),
                        onPressed: () => shareRecital(context, r),
                      ),
                    if (r.canModerate && _router != null)
                      IconButton(
                        key: const Key('live-regie'),
                        tooltip: l10n.regieTitle,
                        color: NafarBrand.ivory,
                        icon: const Icon(Icons.tune, size: 20),
                        onPressed: _openRegie,
                      ),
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
              if (r != null && r.canModerate && r.onAir) JoinRequestBanner(recitalId: id),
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
                                ? GestureDetector(
                                    key: const Key('live-my-tile'),
                                    onDoubleTap: guestHere && air.camera ? flip : null,
                                    child: StageTile(
                                      key: Key('live-tile-${sp.id}'),
                                      name: l10n.liveYou,
                                      stream: guestHere && air.camera ? pub.preview : null,
                                      mirror: air.front,
                                      muted: !guestHere || air.muted || sp.muted,
                                      soundOnly: !sp.showsCamera || !guestHere || !air.camera,
                                    ),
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
                          Align(alignment: AlignmentDirectional.centerStart, child: LiveChatLine(m,
                                  onPerson: myId == null || m.userId == myId
                                      ? null
                                      : () async {
                                          if (await confirmBlock(context, ref, m.userId, m.displayName)) await _ctrl.refresh();
                                        })),
                      ],
                    ),
                  ),
                ),
              ),
              if (me != null && me.muted)
                Text(l10n.liveMutedByHost, style: const TextStyle(color: NafarBrand.goldLight, fontSize: 12.5)),
              if (sendsLights && _hint)
                Container(
                  key: const Key('live-light-hint'),
                  margin: const EdgeInsets.only(top: NafarSpacing.sm),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(color: const Color(0x99081A24), borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    const Icon(Icons.auto_awesome, size: 16, color: NafarBrand.gold),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(l10n.liveTapForLights,
                          style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700, fontSize: 13)),
                    ),
                  ]),
                ),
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
                  if (!hostHere && r != null && r.onAir && r.inside && !r.canHost)
                    JoinButton(
                      recital: r,
                      onAsk: ({required bool forMinor}) =>
                          unawaited(_asMember(() => _ctrl.askToSpeak(forMinor: forMinor))),
                    ),
                ]),
              ),
              if (r != null && r.onAir && r.mySpeakStatus == SpeakStatus.pending)
                JoinPending(onCancel: () {
                  _tookBack = true;
                  unawaited(_ctrl.stopSpeaking());
                }),
              // The host invites me on stage while I am watching: answer here, over the picture.
              if (r != null && r.onAir && r.mySpeakStatus == SpeakStatus.invited)
                _StageInvite(
                  host: r.hostName,
                  contest: r.contestInvite,
                  onAccept: _accept,
                  onAcceptChild: () => _accept(forMinor: true),
                  onDecline: _ctrl.stopSpeaking,
                ),
              if (myControls && !hostHere && !guestHere && !air.busy)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.md),
                  child: Text(iAmOnStage ? l10n.liveAccepted : l10n.liveHostReady,
                      key: const Key('live-accepted'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: NafarBrand.goldLight, fontWeight: FontWeight.w800)),
                ),
              if (myControls)
                LiveControls(recital: r, me: me, onLeave: iAmOnStage ? () => unawaited(_leaveStage()) : null),
              if (air.error != null && air.recitalId == id) WatchErrorText(air.error!, onDark: true),
            ]),
          ),
          if (r != null && r.onAir && (r.inside || r.canModerate))
            Positioned.fill(
              child: ContestMoments(id, onWinner: () => _lights.currentState?.burst(40)),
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
    required this.contest,
    required this.onAccept,
    required this.onAcceptChild,
    required this.onDecline,
  });

  final String host;
  final bool contest;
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
        Text(contest ? l10n.contestInviteTitle(host) : l10n.stageInviteTitle(host),
            style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w800)),
        const SizedBox(height: NafarSpacing.sm),
        Wrap(spacing: NafarSpacing.sm, children: <Widget>[
          FilledButton(
            key: const Key('live-stage-accept'),
            style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarColors.stage),
            onPressed: onAccept,
            child: Text(l10n.recitalAcceptInvite),
          ),
          if (!contest)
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
