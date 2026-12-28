import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../data/watch_repository.dart';
import 'share_invite.dart';
import 'watch_widgets.dart';

/// The contest of a live, asked again every few seconds while a screen shows it.
final contestProvider = StreamProvider.autoDispose.family<Contest, String>((ref, id) {
  final repo = ref.watch(watchRepositoryProvider);
  final events = StreamController<Contest>();
  var fetching = false;
  Future<void> read() async {
    if (fetching || events.isClosed) return;
    fetching = true;
    try {
      final contest = await repo.contest(id);
      if (!events.isClosed) events.add(contest);
    } on Object catch (e) {
      if (!events.isClosed) events.addError(e);
    } finally {
      fetching = false;
    }
  }

  unawaited(read());
  final timer = Timer.periodic(const Duration(seconds: 4), (_) => unawaited(read()));
  ref.onDispose(() {
    timer.cancel();
    unawaited(events.close());
  });
  return events.stream;
});

String _headline(BuildContext context, Contest c) {
  final l10n = context.l10n;
  return switch (c.phase) {
    ContestPhase.idle => l10n.contestIdle,
    ContestPhase.inviting => l10n.contestInviting,
    ContestPhase.performing when c.turn == null => l10n.contestPerforming,
    ContestPhase.performing => c.myTurn ? l10n.contestMyTurn : l10n.contestTurnOf(c.nameOf(c.turn!)),
    ContestPhase.finished => l10n.contestFinished,
    ContestPhase.voting => c.voted ? l10n.contestVoted : l10n.contestVoting,
    ContestPhase.closed => l10n.contestClosed,
    ContestPhase.winner => l10n.contestWinnerIs(c.nameOf(c.winner ?? '')),
    ContestPhase.cancelled => c.staff ? l10n.contestIdle : l10n.contestCancelled,
  };
}

void _openDesk(BuildContext context, String id) => unawaited(showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ContestDesk(id),
    ));

/// Where the contest stands, in one line; a tap opens the desk (moderators) or the vote.
class ContestBanner extends ConsumerWidget {
  const ContestBanner(this.id, {required this.staff, super.key});

  final String id;
  final bool staff;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(contestProvider(id)).valueOrNull ?? Contest.none;
    final over = c.phase == ContestPhase.idle || c.phase == ContestPhase.cancelled;
    if (!staff && over) return const SizedBox.shrink();
    final label = !c.staff && over ? context.l10n.contestIdle : _headline(context, c);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Semantics(
        liveRegion: true,
        child: FilledButton.icon(
          key: const Key('contest-banner'),
          style: FilledButton.styleFrom(
            backgroundColor: NafarBrand.goldLight,
            foregroundColor: NafarBrand.navy,
            minimumSize: const Size(0, 42),
          ),
          icon: Icon(c.turn != null ? Icons.mic : Icons.emoji_events_outlined, size: 20),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          onPressed: () => _openDesk(context, id),
        ),
      ),
    );
  }
}

/// Over the live: opens the vote by itself when it starts, and shows the winner to everyone.
class ContestMoments extends ConsumerStatefulWidget {
  const ContestMoments(this.id, {super.key, this.onWinner});

  final String id;
  final VoidCallback? onWinner;

  @override
  ConsumerState<ContestMoments> createState() => _ContestMomentsState();
}

class _ContestMomentsState extends ConsumerState<ContestMoments> {
  ContestPhase? _last;
  String? _asked; // the contest whose vote was already offered on this screen
  String? _winner;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _changed(Contest c) {
    final before = _last;
    _last = c.phase;
    // Not over a sheet the person is using, nor while they write a comment: a little later then.
    final writing = FocusManager.instance.primaryFocus?.context?.widget is EditableText;
    if (c.canVote && _asked != c.id && !writing && (ModalRoute.of(context)?.isCurrent ?? true)) {
      _asked = c.id;
      _openDesk(context, widget.id);
    }
    // Only when it is announced: someone who comes in later reads it in the banner.
    if (c.phase == ContestPhase.winner && before != null && before != ContestPhase.winner) {
      setState(() => _winner = c.nameOf(c.winner ?? ''));
      widget.onWinner?.call();
      _hide?.cancel();
      _hide = Timer(const Duration(seconds: 12), _close);
    }
  }

  void _close() {
    _hide?.cancel();
    if (mounted) setState(() => _winner = null);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<Contest>>(contestProvider(widget.id), (_, next) {
      final c = next.valueOrNull;
      if (c != null) _changed(c);
    });
    final winner = _winner;
    return winner == null ? const SizedBox.shrink() : WinnerCurtain(name: winner, onClose: _close);
  }
}

/// The winner's name in large, in gold light. Still when the phone asks for less motion.
class WinnerCurtain extends StatefulWidget {
  const WinnerCurtain({super.key, required this.name, required this.onClose});

  final String name;
  final VoidCallback onClose;

  @override
  State<WinnerCurtain> createState() => _WinnerCurtainState();
}

class _WinnerCurtainState extends State<WinnerCurtain> with SingleTickerProviderStateMixin {
  late final AnimationController _rays = AnimationController(vsync: this, duration: const Duration(seconds: 40));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _rays.stop();
    } else if (!_rays.isAnimating) {
      unawaited(_rays.repeat());
    }
  }

  @override
  void dispose() {
    _rays.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      liveRegion: true,
      child: GestureDetector(
        key: const Key('contest-winner'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onClose,
        child: ColoredBox(
          color: const Color(0xE6050F15),
          child: Stack(children: <Widget>[
            Positioned.fill(child: CustomPaint(painter: _RaysPainter(_rays))),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(NafarSpacing.xl),
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0.85, end: 1),
                  duration: NafarMotion.of(context, const Duration(milliseconds: 600)),
                  curve: Curves.easeOutBack,
                  builder: (_, scale, child) => Transform.scale(scale: scale, child: child),
                  child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    const Icon(Icons.emoji_events, size: 56, color: NafarBrand.goldLight),
                    const SizedBox(height: NafarSpacing.md),
                    Text(l10n.contestWinnerTitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: NafarBrand.goldLight, fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: NafarSpacing.xl),
                    InitialsAvatar(widget.name, size: 120),
                    const SizedBox(height: NafarSpacing.lg),
                    Text(widget.name,
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .displaySmall
                            ?.copyWith(color: NafarBrand.ivory, fontWeight: FontWeight.w700)),
                    const SizedBox(height: NafarSpacing.md),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: Text(l10n.contestWinnerNote,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: NafarColors.onStageMuted, height: 1.45)),
                    ),
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _RaysPainter extends CustomPainter {
  _RaysPainter(this.turn) : super(repaint: turn);

  final Animation<double> turn;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.42);
    final radius = size.longestSide * 0.75;
    final paint = Paint()
      ..shader = const RadialGradient(colors: <Color>[Color(0x55E2C68B), Color(0x00E2C68B)])
          .createShader(Rect.fromCircle(center: center, radius: radius));
    const rays = 14;
    const width = math.pi / rays * 0.7;
    for (int i = 0; i < rays; i++) {
      final a = (i / rays + turn.value) * 2 * math.pi;
      canvas.drawPath(
        Path()
          ..moveTo(center.dx, center.dy)
          ..lineTo(center.dx + radius * math.cos(a - width / 2), center.dy + radius * math.sin(a - width / 2))
          ..lineTo(center.dx + radius * math.cos(a + width / 2), center.dy + radius * math.sin(a + width / 2))
          ..close(),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_RaysPainter old) => old.turn != turn;
}

/// The moderator runs the contest step by step here; the audience votes here.
class ContestDesk extends ConsumerStatefulWidget {
  const ContestDesk(this.id, {super.key});

  final String id;

  @override
  ConsumerState<ContestDesk> createState() => _ContestDeskState();
}

class _ContestDeskState extends ConsumerState<ContestDesk> {
  static const maxPeople = 8;

  final _picked = <String>{};
  final _comment = TextEditingController();
  List<AudienceMember>? _audience;
  String? _candidate;
  int _stars = 5;
  bool _busy = false;
  Object? _error;

  WatchRepository get _repo => ref.read(watchRepositoryProvider);

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() act, {bool close = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await act();
      if (!mounted) return;
      ref.invalidate(contestProvider(widget.id));
      if (close) Navigator.of(context).pop();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _act(String action, {String? candidate, bool close = false}) =>
      _run(() => _repo.contestAction(widget.id, action, candidate: candidate), close: close);

  Future<void> _showAudience(Contest c) => _run(() async {
        final rows = await _repo.audience(widget.id);
        _audience = <AudienceMember>[
          for (final m in rows)
            if (m.seated && m.hasProfile && !m.isModerator && !c.accepted.contains(m.userId)) m,
        ];
        _picked.removeWhere((id) => !_audience!.any((m) => m.userId == id));
      });

  Future<void> _inviteAudience() => _run(() async {
        await _repo.inviteToContest(widget.id, _picked.toList());
        _picked.clear();
        _audience = null;
      });

  Future<void> _inviteByName(Contest c) async {
    final inviting = c.phase == ContestPhase.inviting;
    final n = await showInvitePeopleSheet(
      context,
      hint: context.l10n.contestInviteHelp,
      max: inviting ? maxPeople - c.members.length : maxPeople,
      onInvite: (people) async {
        await _repo.inviteToContest(widget.id, <String>[for (final p in people) p.userId]);
        return people.length;
      },
    );
    if (n != null && mounted) ref.invalidate(contestProvider(widget.id));
  }

  Future<bool> _confirm(String title, String body, String yes, String no) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
            FilledButton(
              key: const Key('contest-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _announce(ContestMember m) async {
    final l10n = context.l10n;
    final yes = await _confirm(
        l10n.contestAnnounceTitle(m.name), l10n.contestAnnounceBody, l10n.contestAnnounce, l10n.cancel);
    if (yes && mounted) await _act('winner', candidate: m.id, close: true);
  }

  Future<void> _cancel() async {
    final l10n = context.l10n;
    final yes =
        await _confirm(l10n.contestCancel, l10n.contestCancelConfirm, l10n.contestCancel, l10n.contestKeep);
    if (yes && mounted) await _act('cancel');
  }

  @override
  Widget build(BuildContext context) {
    // The result is shown over the live: the audience's sheet gives way to it.
    ref.listen<AsyncValue<Contest>>(contestProvider(widget.id), (_, next) {
      final c = next.valueOrNull;
      if (c != null && !c.staff && c.phase == ContestPhase.winner && (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.of(context).pop();
      }
    });
    final state = ref.watch(contestProvider(widget.id));
    final c = state.valueOrNull;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: ListView(
            key: const Key('contest-desk'),
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.xl),
            children: <Widget>[
              if (c == null)
                state.hasError ? WatchErrorText(state.error!) : const LinearProgressIndicator()
              else ...<Widget>[
                if (c.canVote) ..._vote(c) else if (c.staff) ..._desk(c) else ..._follow(c),
                if (_error != null)
                  Padding(padding: const EdgeInsets.only(top: NafarSpacing.md), child: WatchErrorText(_error!)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Text _title(String text) => Text(text, style: Theme.of(context).textTheme.titleLarge);

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.only(top: NafarSpacing.xs, bottom: NafarSpacing.md),
        child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.4)),
      );

  Widget _next(String key, String label, VoidCallback? onPressed) => Padding(
        padding: const EdgeInsets.only(top: NafarSpacing.md),
        child: FilledButton(
          key: Key('contest-$key'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: _busy ? null : onPressed,
          child: Text(label, textAlign: TextAlign.center),
        ),
      );

  // ------------------------------------------------------------------ the audience
  List<Widget> _follow(Contest c) => <Widget>[
        _title(_headline(context, c)),
        const SizedBox(height: NafarSpacing.sm),
        for (final m in c.members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: InitialsAvatar(m.name, size: 40),
            title: Text(m.name),
            trailing: c.winner == m.id
                ? const Icon(Icons.emoji_events, color: NafarBrand.gold)
                : c.turn == m.id
                    ? const Icon(Icons.mic, color: NafarBrand.gold)
                    : null,
          ),
      ];

  List<Widget> _vote(Contest c) {
    final l10n = context.l10n;
    final chosen = c.members.where((m) => m.id == _candidate).firstOrNull;
    return <Widget>[
      _title(l10n.contestVoteTitle),
      _note(l10n.contestVoteHint),
      for (final m in c.members)
        Padding(
          padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
          child: Semantics(
            selected: chosen == m,
            child: ListTile(
              key: Key('contest-candidate-${m.id}'),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(NafarRadius.card),
                side: BorderSide(
                    color: chosen == m ? NafarBrand.gold : Theme.of(context).dividerColor, width: chosen == m ? 2 : 1),
              ),
              leading: InitialsAvatar(m.name, size: 44),
              title: Text(m.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              trailing: Icon(chosen == m ? Icons.check_circle : Icons.circle_outlined,
                  color: chosen == m ? NafarBrand.gold : null),
              onTap: _busy ? null : () => setState(() => _candidate = m.id),
            ),
          ),
        ),
      if (chosen != null) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: Text(l10n.contestStars)),
          for (int i = 1; i <= 5; i++)
            IconButton(
              key: Key('contest-star-$i'),
              tooltip: '$i/5',
              visualDensity: VisualDensity.compact,
              icon: Icon(i <= _stars ? Icons.star : Icons.star_border, color: NafarBrand.gold),
              onPressed: () => setState(() => _stars = i),
            ),
        ]),
        TextField(
          key: const Key('contest-comment'),
          controller: _comment,
          maxLength: 300,
          decoration: InputDecoration(labelText: l10n.contestComment, counterText: ''),
        ),
      ],
      _next(
        'vote',
        chosen == null ? l10n.contestVoteChoose : l10n.contestVoteFor(chosen.name),
        chosen == null
            ? null
            : () => _run(
                () => _repo.voteInContest(widget.id, candidate: chosen.id, score: _stars, comment: _comment.text),
                close: true),
      ),
    ];
  }

  // ------------------------------------------------------------------ the moderator
  List<Widget> _desk(Contest c) {
    final l10n = context.l10n;
    final fresh = c.phase == ContestPhase.idle || c.phase == ContestPhase.cancelled || c.phase == ContestPhase.winner;
    return <Widget>[
      _title(_headline(context, c)),
      const SizedBox(height: NafarSpacing.md),
      _Steps(c.phase),
      const SizedBox(height: NafarSpacing.md),
      if (c.phase != ContestPhase.cancelled)
        for (final m in c.members) _member(c, m),
      if (c.phase == ContestPhase.performing) _note(l10n.contestMicRule),
      if (c.phase == ContestPhase.voting || c.phase == ContestPhase.closed) _note(l10n.contestOnlyYou),
      if (fresh || c.phase == ContestPhase.inviting) ..._invite(c),
      ...switch (c.phase) {
        ContestPhase.inviting => <Widget>[
            if (c.accepted.length < 2) _note(l10n.contestStartWait) else if (!c.live) _note(l10n.contestStartLive),
            _next('start', l10n.contestStart, c.live && c.accepted.length >= 2 ? () => _act('start') : null),
          ],
        ContestPhase.performing => <Widget>[
            if (c.turn != null)
              TextButton(
                  key: const Key('contest-free'),
                  onPressed: _busy ? null : () => _act('turn'),
                  child: Text(l10n.contestFreeMics)),
            _next('finish', l10n.contestFinish, () => _act('finish')),
          ],
        ContestPhase.finished => <Widget>[_next('open', l10n.contestOpenVote, () => _act('open'))],
        ContestPhase.voting => <Widget>[_next('close', l10n.contestCloseVote, () => _act('close'))],
        _ => const <Widget>[],
      },
      if (c.comments.isNotEmpty) ...<Widget>[
        const SizedBox(height: NafarSpacing.lg),
        Text(l10n.contestWords, style: Theme.of(context).textTheme.titleMedium),
        for (final w in c.comments)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(w.text),
            subtitle: Text(c.nameOf(w.memberId)),
          ),
      ],
      if (!fresh && c.phase != ContestPhase.closed)
        Padding(
          padding: const EdgeInsets.only(top: NafarSpacing.sm),
          child: TextButton(
            key: const Key('contest-cancel'),
            style: TextButton.styleFrom(foregroundColor: NafarColors.danger),
            onPressed: _busy ? null : _cancel,
            child: Text(l10n.contestCancel),
          ),
        ),
    ];
  }

  Widget _member(Contest c, ContestMember m) {
    final l10n = context.l10n;
    final tally = c.tallies[m.id];
    final speaking = c.turn == m.id;
    final counted = c.phase == ContestPhase.voting || c.phase == ContestPhase.closed || c.phase == ContestPhase.winner;
    return ListTile(
      key: Key('contest-member-${m.id}'),
      contentPadding: EdgeInsets.zero,
      leading: InitialsAvatar(m.name, size: 40),
      title: Text(m.name),
      subtitle: Text(switch (c.phase) {
        ContestPhase.inviting => c.accepted.contains(m.id) ? l10n.contestAccepted : l10n.contestPending,
        ContestPhase.performing => speaking
            ? l10n.contestHasMic
            : c.passed.contains(m.id)
                ? l10n.contestPassed
                : l10n.contestNotYet,
        _ when counted => <String>[
            l10n.contestVotes(tally?.votes ?? 0),
            if (tally != null) '${tally.average.toStringAsFixed(1)} / 5',
          ].join(' · '),
        _ => '',
      }),
      trailing: switch (c.phase) {
        ContestPhase.performing => speaking
            ? const Icon(Icons.mic, color: NafarBrand.gold)
            : _side(OutlinedButton(
                key: Key('contest-turn-${m.id}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: _busy ? null : () => _act('turn', candidate: m.id),
                child: Text(l10n.contestGiveMic, textAlign: TextAlign.center))),
        ContestPhase.closed => _side(FilledButton(
            key: Key('contest-choose-${m.id}'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: _busy ? null : () => _announce(m),
            child: Text(l10n.contestChoose, textAlign: TextAlign.center))),
        ContestPhase.winner when c.winner == m.id => const Icon(Icons.emoji_events, color: NafarBrand.gold),
        _ => null,
      },
    );
  }

  /// A button beside a name: whatever the language or the text size, the name keeps its room.
  Widget _side(Widget button) => ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: button);

  List<Widget> _invite(Contest c) {
    final l10n = context.l10n;
    final audience = _audience;
    final again = c.phase == ContestPhase.winner;
    final left = c.phase == ContestPhase.inviting ? maxPeople - c.members.length : maxPeople;
    return <Widget>[
      if (again) ...<Widget>[
        const Divider(height: NafarSpacing.xl),
        Text(l10n.contestNew, style: Theme.of(context).textTheme.titleMedium),
      ],
      _note(l10n.contestInviteHelp),
      Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.sm, children: <Widget>[
        OutlinedButton.icon(
          key: const Key('contest-by-name'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
          icon: const Icon(Icons.search),
          label: Text(l10n.contestInviteByName),
          onPressed: _busy || left <= 0 ? null : () => _inviteByName(c),
        ),
        if (c.live)
          OutlinedButton.icon(
            key: const Key('contest-from-audience'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.people_alt_outlined),
            label: Text(l10n.contestInviteAudience),
            onPressed: _busy ? null : () => _showAudience(c),
          ),
      ]),
      if (audience != null) ...<Widget>[
        if (audience.isEmpty) _note(l10n.contestNoAudience),
        for (final m in audience)
          CheckboxListTile(
            key: Key('contest-pick-${m.userId}'),
            contentPadding: EdgeInsets.zero,
            title: Text(m.displayName),
            value: _picked.contains(m.userId),
            onChanged: _busy
                ? null
                : (on) => setState(() => on == true ? _picked.add(m.userId) : _picked.remove(m.userId)),
          ),
        if (audience.isNotEmpty)
          _next('invite', l10n.contestInviteChosen(_picked.length), _picked.isEmpty ? null : _inviteAudience),
      ],
    ];
  }
}

/// The four steps of a contest, the current one lit.
class _Steps extends StatelessWidget {
  const _Steps(this.phase);

  final ContestPhase phase;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final at = switch (phase) {
      ContestPhase.idle || ContestPhase.cancelled || ContestPhase.inviting => 0,
      ContestPhase.performing || ContestPhase.finished => 1,
      ContestPhase.voting => 2,
      ContestPhase.closed || ContestPhase.winner => 3,
    };
    final names = <String>[
      l10n.contestStepInvite,
      l10n.contestStepRecite,
      l10n.contestStepVote,
      l10n.contestStepWinner,
    ];
    return Row(children: <Widget>[
      for (int i = 0; i < names.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: Column(children: <Widget>[
            Container(
              height: 4,
              decoration: BoxDecoration(
                color: i <= at ? NafarBrand.gold : Theme.of(context).dividerColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 4),
            Text(names[i],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: i == at ? FontWeight.w800 : FontWeight.w500)),
          ]),
        ),
      ],
    ]);
  }
}
