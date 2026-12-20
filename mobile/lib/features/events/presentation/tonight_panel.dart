import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/tonight.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../data/events_repository.dart';

/// The night itself, for everyone: is there room, should I come, where else can I watch.
/// Born from Dakar Arena (13 December 2026): no one should travel to a full venue.
class TonightPanel extends ConsumerWidget {
  const TonightPanel({super.key, required this.eventId});
  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(tonightProvider(eventId));
    final t = async.valueOrNull;
    if (t == null || t.venues.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    final soldOut = t.main.isNotEmpty && t.main.every((v) => v.soldOut || v.door == 'full' || v.door == 'closed');
    return Column(
      key: const Key('tonight-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: NafarSpacing.lg),
        Text(l10n.tonightTitle, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: NafarSpacing.sm),
        if (soldOut)
          Container(
            key: const Key('tonight-do-not-come'),
            padding: const EdgeInsets.all(NafarSpacing.lg),
            decoration: BoxDecoration(
              color: NafarColors.dangerBg,
              borderRadius: BorderRadius.circular(NafarRadius.lg),
              border: Border.all(color: NafarColors.danger),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              const Icon(Icons.do_not_disturb_on_outlined, color: NafarColors.danger),
              const SizedBox(width: NafarSpacing.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(l10n.tonightFullTitle,
                      style: const TextStyle(fontWeight: FontWeight.w800, color: NafarColors.danger)),
                  const SizedBox(height: 4),
                  Text(l10n.tonightFullBody, style: const TextStyle(height: 1.4)),
                ]),
              ),
            ]),
          ),
        for (final v in t.main) _VenueGauge(v),
        if (t.remoteEnabled || t.liveSessionId != null) ...<Widget>[
          const SizedBox(height: NafarSpacing.md),
          FilledButton.icon(
            key: const Key('tonight-watch-here'),
            icon: Icon(t.liveOnAir ? Icons.sensors : Icons.podcasts_outlined),
            label: Text(t.liveOnAir ? l10n.tonightWatchNow : l10n.tonightWatchHere),
            onPressed: () => context.push(Routes.eventLive(eventId)),
          ),
        ],
        if (t.screens.isNotEmpty) ...<Widget>[
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.tonightScreens, style: Theme.of(context).textTheme.titleSmall),
          Text(l10n.tonightScreensHint, style: const TextStyle(color: NafarColors.textMuted, fontSize: 13)),
          for (final v in t.screens) _VenueGauge(v, compact: true),
        ],
      ],
    );
  }
}

class _VenueGauge extends StatelessWidget {
  const _VenueGauge(this.v, {this.compact = false});
  final TonightVenue v;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (Color color, String label) = switch (v.door) {
      'closed' => (NafarColors.danger, l10n.doorClosed),
      'full' => (NafarColors.danger, l10n.doorFull),
      'filling' => (NafarColors.warning, l10n.doorFilling),
      _ => (NafarColors.success, l10n.doorOpen),
    };
    return Container(
      key: Key('tonight-venue-${v.eventVenueId}'),
      margin: const EdgeInsets.only(top: NafarSpacing.sm),
      padding: const EdgeInsets.all(NafarSpacing.md),
      decoration: BoxDecoration(
        color: NafarColors.surface,
        borderRadius: BorderRadius.circular(NafarRadius.lg),
        border: Border.all(color: NafarColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Row(children: <Widget>[
          Icon(v.screening ? Icons.tv : Icons.stadium_outlined, color: NafarColors.primary, size: 20),
          const SizedBox(width: NafarSpacing.sm),
          Expanded(
            child: Text('${v.name} · ${v.city}',
                style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
            child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12.5)),
          ),
        ]),
        const SizedBox(height: NafarSpacing.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: v.fillPercent / 100),
            duration: NafarMotion.of(context, const Duration(milliseconds: 600)),
            builder: (_, f, __) => LinearProgressIndicator(
              value: f,
              minHeight: compact ? 6 : 10,
              color: color,
              backgroundColor: NafarColors.sand100,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          v.soldOut && !v.screening ? '${l10n.tonightInside(v.fillPercent)} · ${l10n.tonightSoldOut}' : l10n.tonightInside(v.fillPercent),
          style: const TextStyle(color: NafarColors.textMuted, fontSize: 12.5),
        ),
        if (v.message.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          Text(v.message, style: const TextStyle(height: 1.4)),
        ],
      ]),
    );
  }
}
