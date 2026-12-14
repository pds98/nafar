import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/connect.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/simulated_badge.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/connect_controller.dart';
import 'connect_widgets.dart';

/// A live hosted in a room. Outside a recitation: viewers and likes. During
/// a recitation: no counter and no like, only the silent Light.
class RoomLiveScreen extends ConsumerWidget {
  const RoomLiveScreen({super.key, required this.liveId});

  final String liveId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(roomLiveControllerProvider(liveId));
    final ctrl = ref.read(roomLiveControllerProvider(liveId).notifier);
    final l = s.live;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(l?.roomName ?? ''),
        actions: <Widget>[
          if (l != null && !l.canHost)
            IconButton(
              key: const Key('connect-live-report'),
              tooltip: l10n.connectReport,
              icon: const Icon(Icons.flag_outlined),
              onPressed: () async {
                final reason = await pickReportReason(context);
                if (reason == null) return;
                await ctrl.report(reason);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.connectReportSent)));
                }
              },
            ),
        ],
      ),
      body: l == null
          ? (s.error != null
              ? Center(child: ConnectErrorText(s.error!))
              : const Center(child: CircularProgressIndicator()))
          : ListView(
              padding: const EdgeInsets.all(NafarSpacing.gutter),
              children: <Widget>[
                Text(l.title, style: text.headlineSmall),
                const SizedBox(height: NafarSpacing.xs),
                Text(l10n.connectHostedBy(l.hostName),
                    style: const TextStyle(color: NafarColors.textMuted)),
                const SizedBox(height: NafarSpacing.md),
                Wrap(
                  spacing: NafarSpacing.sm,
                  runSpacing: NafarSpacing.xs,
                  children: <Widget>[
                    _statusPill(context, l),
                    if (l.featuresMinor)
                      StatusPill(
                          label: l10n.connectChildPill, tone: PillTone.warning),
                    if (l.simulated && l.onAir) const SimulatedBadge(),
                  ],
                ),
                if (l.reviewNote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: NafarSpacing.sm),
                    child: Text(l10n.connectReviewNote(l.reviewNote)),
                  ),
                if (s.error != null) ConnectErrorText(s.error!),
                const SizedBox(height: NafarSpacing.xl),
                if (l.recitationActive)
                  Container(
                    key: const Key('connect-recitation'),
                    padding: const EdgeInsets.all(NafarSpacing.lg),
                    decoration: BoxDecoration(
                      color: NafarColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(NafarRadius.card),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(l10n.connectRecitationOn, style: text.titleSmall),
                        const SizedBox(height: NafarSpacing.xs),
                        Text(l10n.connectRecitationHint),
                      ],
                    ),
                  ),
                if (l.onAir) ...<Widget>[
                  const SizedBox(height: NafarSpacing.lg),
                  FilledButton.icon(
                    key: const Key('connect-listen'),
                    icon: Icon(s.playing ? Icons.stop : Icons.play_arrow),
                    label:
                        Text(s.playing ? l10n.connectStop : l10n.connectListen),
                    onPressed:
                        s.starting ? null : (s.playing ? ctrl.stop : ctrl.play),
                  ),
                  const SizedBox(height: NafarSpacing.lg),
                  if (!l.recitationActive) ...<Widget>[
                    if (l.viewers != null)
                      Text(l10n.connectViewers(l.viewers!),
                          key: const Key('connect-viewers')),
                    const SizedBox(height: NafarSpacing.sm),
                    OutlinedButton.icon(
                      key: const Key('connect-live-like'),
                      icon: Icon(
                          l.likedByMe ? Icons.favorite : Icons.favorite_border),
                      label: Text(l10n.connectLikes(l.likes ?? 0)),
                      onPressed: ctrl.toggleLike,
                    ),
                  ],
                  const SizedBox(height: NafarSpacing.sm),
                  OutlinedButton.icon(
                    key: const Key('connect-light'),
                    icon: Icon(l.litByMe ? Icons.star : Icons.star_border),
                    label:
                        Text(l.litByMe ? l10n.connectLit : l10n.connectLight),
                    onPressed: l.litByMe ? null : ctrl.light,
                  ),
                  if (l.lights != null)
                    Padding(
                      padding: const EdgeInsets.only(top: NafarSpacing.xs),
                      child: Text(l10n.connectLights(l.lights!),
                          style: const TextStyle(color: NafarColors.textMuted)),
                    ),
                ],
                const SizedBox(height: NafarSpacing.xl),
                Text(l10n.connectNotRecorded,
                    style: const TextStyle(color: NafarColors.textMuted)),
                if (l.canHost && l.open) ...<Widget>[
                  const Divider(height: NafarSpacing.xxl),
                  if (l.status == RoomLiveStatus.scheduled)
                    FilledButton(
                      key: const Key('connect-live-start'),
                      onPressed: ctrl.start,
                      child: Text(l10n.connectStart),
                    ),
                  if (l.onAir)
                    OutlinedButton(
                      key: const Key('connect-live-recitation'),
                      onPressed: () => ctrl.setRecitation(!l.recitationActive),
                      child: Text(l.recitationActive
                          ? l10n.connectRecitationStop
                          : l10n.connectRecitationStart),
                    ),
                  const SizedBox(height: NafarSpacing.sm),
                  TextButton(
                    key: const Key('connect-live-end'),
                    onPressed: ctrl.end,
                    child: Text(l10n.connectEnd),
                  ),
                ] else if (l.canModerate && l.open) ...<Widget>[
                  const Divider(height: NafarSpacing.xxl),
                  TextButton(
                    key: const Key('connect-live-end'),
                    onPressed: ctrl.end,
                    child: Text(l10n.connectEnd),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _statusPill(BuildContext context, RoomLive l) {
    final l10n = context.l10n;
    return switch (l.status) {
      RoomLiveStatus.live =>
        StatusPill(label: l10n.connectLiveNow, tone: PillTone.danger),
      RoomLiveStatus.pendingReview =>
        StatusPill(label: l10n.connectStatusPending, tone: PillTone.warning),
      RoomLiveStatus.scheduled => StatusPill(
          label: l10n.connectStatusScheduled(
              Fmt.shortDateTime(context, l.scheduledAt)),
          tone: PillTone.info),
      RoomLiveStatus.rejected => StatusPill(label: l10n.connectStatusRejected),
      RoomLiveStatus.ended => StatusPill(label: l10n.connectStatusEnded),
    };
  }
}
