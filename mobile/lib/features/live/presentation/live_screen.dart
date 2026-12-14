import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/live.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/simulated_badge.dart';
import '../../auth/data/auth_repository.dart';
import '../application/live_controller.dart';
import '../data/live_repository.dart';

/// Main stage, audio only (low bandwidth first).
///
/// Product rules applied here:
/// * during a recitation the interface steps back: no counters, no program
///   chatter; only the player, the reciter on the mic and the silent light;
/// * NAFAR Light is silent: no sound, no animation, one light per person;
/// * no comments, likes or rankings; public numbers are rounded down;
/// * no Quranic text is generated or hard-coded; streaming is simulated with a
///   test tone, never a voice.
class LiveScreen extends StatelessWidget {
  const LiveScreen({super.key, this.eventId});

  final String? eventId;

  @override
  Widget build(BuildContext context) => Theme(
        data: AppTheme.live(),
        child: _LiveBody(eventId: eventId),
      );
}

class _LiveBody extends ConsumerStatefulWidget {
  const _LiveBody({this.eventId});

  final String? eventId;

  @override
  ConsumerState<_LiveBody> createState() => _LiveBodyState();
}

class _LiveBodyState extends ConsumerState<_LiveBody> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const p = NafarPalette.live;
    final sessions = ref.watch(liveSessionsProvider(widget.eventId));
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        foregroundColor: p.ink,
        title: Text(l10n.liveTitle),
        actions: <Widget>[
          if (ref.watch(streamingSimulatedProvider))
            const Padding(
              padding: EdgeInsetsDirectional.only(end: NafarSpacing.lg),
              child: Center(child: SimulatedBadge()),
            ),
        ],
      ),
      body: SafeArea(
        child: sessions.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ErrorView(
            error: e,
            onRetry: () => ref.invalidate(liveSessionsProvider(widget.eventId)),
          ),
          data: (list) {
            if (list.isEmpty) {
              return ListView(
                padding: const EdgeInsets.all(NafarSpacing.gutter),
                children: <Widget>[
                  const _SimulationBanner(),
                  const SizedBox(height: NafarSpacing.xl),
                  Text(
                    l10n.liveNoSession,
                    key: const Key('live-none'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted),
                  ),
                ],
              );
            }
            // On air first, then the next scheduled one.
            final ordered = <LiveSession>[
              ...list.where((s) => s.status == LiveStatus.live),
              ...list.where((s) => s.status != LiveStatus.live),
            ];
            final current = ordered.firstWhere(
              (s) => s.id == _selected,
              orElse: () => ordered.first,
            );
            return _SessionView(
              key: ValueKey(current.id),
              sessionId: current.id,
              others: ordered.length > 1 ? ordered : const <LiveSession>[],
              onSelect: (id) => setState(() => _selected = id),
            );
          },
        ),
      ),
    );
  }
}

class _SimulationBanner extends ConsumerWidget {
  const _SimulationBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(streamingSimulatedProvider)) return const SizedBox.shrink();
    const p = NafarPalette.live;
    final l10n = context.l10n;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('live-simulation-banner'),
        padding: const EdgeInsets.all(NafarSpacing.md),
        decoration: BoxDecoration(
          color: p.surface,
          border: Border.all(color: NafarBrand.goldLight, width: 2),
          borderRadius: BorderRadius.circular(NafarRadius.control),
        ),
        child: Row(
          children: <Widget>[
            const Icon(Icons.science_outlined, color: NafarBrand.goldLight),
            const SizedBox(width: NafarSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    l10n.liveSimulationBanner,
                    style: const TextStyle(
                      color: NafarBrand.goldLight,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    l10n.liveTestTone,
                    style: TextStyle(
                      color: p.muted,
                      fontSize: NafarTypography.smallSize,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionView extends ConsumerWidget {
  const _SessionView({
    super.key,
    required this.sessionId,
    required this.others,
    required this.onSelect,
  });

  final String sessionId;
  final List<LiveSession> others;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    const p = NafarPalette.live;
    final s = ref.watch(liveControllerProvider(sessionId));
    final ctrl = ref.read(liveControllerProvider(sessionId).notifier);
    final session = s.session;
    final live = s.live;
    final recitation = s.recitation;

    final status = switch (live?.status ?? session?.status) {
      LiveStatus.live => l10n.liveOnAir,
      LiveStatus.ended => l10n.liveEnded,
      _ => l10n.liveScheduled(Fmt.dateTime(context, session?.scheduledAt)),
    };

    return ListView(
      padding: const EdgeInsets.all(NafarSpacing.gutter),
      children: <Widget>[
        const _SimulationBanner(),
        if (others.isNotEmpty) ...<Widget>[
          const SizedBox(height: NafarSpacing.md),
          Wrap(
            spacing: NafarSpacing.sm,
            children: <Widget>[
              for (final o in others)
                ChoiceChip(
                  label: Text(o.title),
                  selected: o.id == sessionId,
                  onSelected: (_) => onSelect(o.id),
                ),
            ],
          ),
        ],
        const SizedBox(height: NafarSpacing.lg),
        Text(
          session?.title ?? '',
          style: TextStyle(
            color: p.ink,
            fontSize: NafarTypography.h2Size,
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(status,
            key: const Key('live-status'), style: TextStyle(color: p.muted)),
        if (recitation) ...<Widget>[
          const SizedBox(height: NafarSpacing.md),
          Container(
            key: const Key('live-recitation'),
            padding: const EdgeInsets.all(NafarSpacing.md),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(NafarRadius.control),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.self_improvement_outlined,
                    color: NafarBrand.gold),
                const SizedBox(width: NafarSpacing.sm),
                Expanded(
                  child: Text(l10n.liveRecitationMode,
                      style: TextStyle(color: p.ink)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: NafarSpacing.lg),

        // Stage: audio only. No animation, recitation time.
        Container(
          key: const Key('live-stage'),
          padding: const EdgeInsets.all(NafarSpacing.lg),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(NafarRadius.card),
          ),
          child: Column(
            children: <Widget>[
              const Icon(Icons.graphic_eq, color: NafarBrand.gold, size: 48),
              if (live?.onAir != null) ...<Widget>[
                const SizedBox(height: NafarSpacing.sm),
                Text(
                  l10n.liveRelayOnAir(
                      live!.onAir!.city, live.onAir!.reciterName),
                  key: const Key('live-on-air'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
                ),
              ],
              if (!recitation && live?.next != null)
                Text(
                  l10n.liveRelayNext(live!.next!.city),
                  key: const Key('live-next'),
                  style: TextStyle(
                      color: p.muted, fontSize: NafarTypography.smallSize),
                ),
              const SizedBox(height: NafarSpacing.md),
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  key: const Key('live-play'),
                  style:
                      FilledButton.styleFrom(animationDuration: Duration.zero),
                  onPressed: !s.onAir || s.starting
                      ? null
                      : (s.playing ? ctrl.stop : ctrl.play),
                  icon: Icon(s.playing ? Icons.stop : Icons.play_arrow),
                  label: Text(
                    s.starting
                        ? l10n.liveConnecting
                        : (s.playing ? l10n.liveStop : l10n.livePlay),
                  ),
                ),
              ),
              if (s.audioError) ...<Widget>[
                const SizedBox(height: NafarSpacing.xs),
                Text(
                  l10n.liveAudioError,
                  key: const Key('live-audio-error'),
                  style: TextStyle(
                      color: p.muted, fontSize: NafarTypography.smallSize),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: NafarSpacing.lg),

        // Constellation: static, silent. Numbers only outside recitation.
        _Constellation(lights: live?.lights ?? 0),
        if (!recitation) ...<Widget>[
          const SizedBox(height: NafarSpacing.xs),
          Text(
            (live?.lights ?? 0) > 0
                ? l10n.liveLightsCount(live!.lights!)
                : l10n.liveLightsFew,
            key: const Key('live-lights'),
            textAlign: TextAlign.center,
            style:
                TextStyle(color: p.muted, fontSize: NafarTypography.smallSize),
          ),
          if (live?.audience != null)
            Text(
              live!.audience! > 0
                  ? l10n.liveListeners(live.audience!)
                  : l10n.liveListenersFew,
              key: const Key('live-audience'),
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: p.muted, fontSize: NafarTypography.smallSize),
            ),
        ],
        const SizedBox(height: NafarSpacing.md),

        // Silent light: no animation, no sound, no notification.
        SizedBox(
          height: 56,
          child: FilledButton.icon(
            key: const Key('live-light'),
            style: FilledButton.styleFrom(
              backgroundColor: NafarBrand.gold,
              foregroundColor: NafarBrand.navy,
              disabledBackgroundColor: p.surface,
              disabledForegroundColor: NafarBrand.goldLight,
              animationDuration: Duration.zero,
            ),
            icon: Icon(s.lit ? Icons.star : Icons.star_border),
            label: Text(s.lit ? l10n.liveLightOn : l10n.liveLightOff),
            onPressed: s.lit || !s.onAir ? null : ctrl.light,
          ),
        ),
        const SizedBox(height: NafarSpacing.xs),
        Text(
          s.needsSignIn ? l10n.liveLightSignIn : l10n.liveLightHint,
          key: const Key('live-light-hint'),
          textAlign: TextAlign.center,
          style: TextStyle(color: p.muted, fontSize: NafarTypography.smallSize),
        ),
        const SizedBox(height: NafarSpacing.lg),

        Text(l10n.liveQuality,
            style: TextStyle(color: p.ink, fontWeight: FontWeight.w600)),
        const SizedBox(height: NafarSpacing.xs),
        for (final (kbps, label) in <(int, String)>[
          (48, l10n.liveQualityLow),
          (96, l10n.liveQualityMid),
          (160, l10n.liveQualityHigh),
        ])
          ListTile(
            key: Key('live-quality-$kbps'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              s.kbps == kbps
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: NafarBrand.gold,
            ),
            title: Text(label),
            onTap: () => ctrl.setQuality(kbps),
          ),
        if (!recitation && (session?.relay.isNotEmpty ?? false)) ...<Widget>[
          Divider(color: p.line),
          Text(l10n.liveRelayTitle,
              style: TextStyle(color: p.ink, fontWeight: FontWeight.w600)),
          for (final seg in session!.relay)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                seg.status == RelayStatus.onAir
                    ? Icons.mic
                    : (seg.status == RelayStatus.done
                        ? Icons.check
                        : Icons.place_outlined),
                color: NafarBrand.gold,
              ),
              title: Text('${seg.city} (${seg.country})'),
              subtitle: Text(seg.reciterName),
            ),
        ],
        Divider(color: p.line),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.self_improvement_outlined,
              color: NafarBrand.gold),
          title: Text(l10n.liveDistractionFree),
        ),
        // Deliberately NO comments, likes, reactions or rankings.
      ],
    );
  }
}

/// A still field of points, denser as more lights shine. Never animated.
class _Constellation extends StatelessWidget {
  const _Constellation({required this.lights});

  final int lights;

  @override
  Widget build(BuildContext context) => SizedBox(
        key: const Key('live-constellation'),
        height: 96,
        child: CustomPaint(painter: _ConstellationPainter(lights)),
      );
}

class _ConstellationPainter extends CustomPainter {
  _ConstellationPainter(this.lights);

  final int lights;

  @override
  void paint(Canvas canvas, Size size) {
    // Logarithmic density: a few lights already show; a crowd fills the sky.
    final n =
        lights <= 0 ? 0 : (12 * math.log(lights + 1)).clamp(3, 140).round();
    final rnd = math.Random(7); // fixed: the sky does not jump between polls
    final paint = Paint()..color = NafarBrand.goldLight;
    for (var i = 0; i < n; i++) {
      final o =
          Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
      canvas.drawCircle(o, 1.2 + rnd.nextDouble() * 1.4, paint);
    }
  }

  @override
  bool shouldRepaint(_ConstellationPainter old) => old.lights != lights;
}
