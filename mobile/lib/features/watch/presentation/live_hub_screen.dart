import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../notifications/presentation/notifications_screen.dart';
import '../application/watch_controllers.dart';
import '../data/watch_repository.dart';
import 'watch_widgets.dart';

/// "Live" tab: recitals on air first, then coming up (by time, never by audience).
class LiveHubScreen extends ConsumerWidget {
  const LiveHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final all = ref.watch(openRecitalsProvider);
    final list = all.valueOrNull ?? const <Recital>[];
    final now = list.where((r) => r.onAir).toList();
    final soon = list.where((r) => !r.onAir).toList();
    final invites = ref.watch(invitationsProvider).valueOrNull ?? const <StageInvitation>[];
    return Scaffold(
      backgroundColor: NafarColors.stage,
      appBar: AppBar(
        backgroundColor: NafarColors.stage,
        foregroundColor: NafarBrand.ivory,
        title: Text(l10n.navLive,
            style: const TextStyle(fontFamily: NafarTypography.displayFamily, fontSize: 28, fontWeight: FontWeight.w600)),
        actions: <Widget>[
          const NotificationBell(color: NafarBrand.ivory),
          IconButton(
            key: const Key('live-hub-code'),
            tooltip: l10n.liveHubCode,
            icon: const Icon(Icons.vpn_key_outlined),
            onPressed: () => _joinWithCode(context, ref),
          ),
          IconButton(
            key: const Key('live-hub-create'),
            tooltip: l10n.createRecital,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => context.push(Routes.watchNewRecital),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(openRecitalsProvider),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.xxl),
          children: <Widget>[
            if (all.isLoading && list.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(NafarSpacing.xxl),
                  child: Center(child: CircularProgressIndicator(color: NafarBrand.gold))),
            if (invites.isNotEmpty) ...<Widget>[
              _Heading(l10n.invitationsTitle),
              for (final i in invites) _InvitationTile(i),
            ],
            if (now.isNotEmpty) ...<Widget>[
              _Heading(l10n.liveHubNow),
              for (final r in now) RecitalCard(recital: r, big: true),
            ],
            if (!all.isLoading && now.isEmpty)
              Container(
                margin: const EdgeInsets.only(top: NafarSpacing.md),
                padding: const EdgeInsets.all(NafarSpacing.xl),
                decoration:
                    BoxDecoration(gradient: recitalGradient, borderRadius: BorderRadius.circular(NafarRadius.card)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(l10n.liveHubEmpty, style: const TextStyle(color: NafarBrand.ivory, fontSize: 15, height: 1.45)),
                  const SizedBox(height: NafarSpacing.lg),
                  FilledButton(
                    key: const Key('live-hub-empty-create'),
                    style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
                    onPressed: () => context.push(Routes.watchNewRecital),
                    child: Text(l10n.createRecital),
                  ),
                ]),
              ),
            if (soon.isNotEmpty) ...<Widget>[
              _Heading(l10n.liveHubSoon),
              for (final r in soon) RecitalCard(recital: r),
            ],
            const SizedBox(height: NafarSpacing.xl),
            ListTile(
              key: const Key('live-hub-main-stage'),
              tileColor: NafarColors.stageSurface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NafarRadius.control)),
              leading: const Icon(Icons.stadium_outlined, color: NafarBrand.gold),
              title: Text(l10n.liveHubMainStage, style: const TextStyle(color: NafarBrand.ivory)),
              subtitle: Text(l10n.liveHubMainStageHint, style: const TextStyle(color: NafarColors.onStageMuted)),
              trailing: const Icon(Icons.chevron_right, color: NafarColors.onStageMuted),
              onTap: () => context.push(Routes.mainStage),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _joinWithCode(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.liveHubCode),
        content: TextField(
          key: const Key('live-hub-code-field'),
          controller: ctrl,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: l10n.liveHubCodeHint),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: Text(l10n.liveHubJoin)),
        ],
      ),
    );
    ctrl.dispose();
    if (code == null || code.isEmpty || !context.mounted) return;
    try {
      final r = await ref.read(watchRepositoryProvider).joinByCode(code);
      if (context.mounted) await context.push(Routes.watchRecital(r.id));
    } on Object catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(watchError(context, e))));
      }
    }
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: NafarSpacing.xl, bottom: NafarSpacing.md),
        child: Text(text, style: const TextStyle(color: NafarBrand.ivory, fontSize: 15, fontWeight: FontWeight.w800)),
      );
}

class RecitalCard extends StatelessWidget {
  const RecitalCard({super.key, required this.recital, this.big = false, this.onDark = true});

  final Recital recital;
  final bool big;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = recital;
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Material(
        color: NafarColors.stageSurface,
        borderRadius: BorderRadius.circular(NafarRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('recital-card-${r.id}'),
          onTap: () => context.push(Routes.watchRecital(r.id)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Container(
              height: big ? 150 : 96,
              decoration: const BoxDecoration(gradient: recitalGradient),
              padding: const EdgeInsets.all(NafarSpacing.md),
              child: Stack(children: <Widget>[
                Align(
                  alignment: Alignment.center,
                  child: Icon(Icons.graphic_eq, size: big ? 56 : 36, color: const Color(0x66C9A45C)),
                ),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  if (r.onAir) const LiveBadge() else GlassChip(Fmt.shortDateTime(context, r.scheduledAt)),
                  const SizedBox(width: 6),
                  if (r.recitationActive) GlassChip(l10n.recitalRecitationOn),
                  const Spacer(),
                  GlassChip(riwayaLabel(r.riwaya)),
                ]),
                if (r.audience != RecitalAudience.public)
                  Align(alignment: Alignment.bottomLeft, child: GlassChip(audienceLabel(context, r.audience))),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(NafarSpacing.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Row(children: <Widget>[
                  InitialsAvatar(r.hostName, size: 36),
                  const SizedBox(width: NafarSpacing.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                      Text(r.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: NafarBrand.ivory, fontSize: 15, fontWeight: FontWeight.w800)),
                      Text(l10n.recitalHostedBy(r.hostName),
                          style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12.5)),
                    ]),
                  ),
                ]),
                const SizedBox(height: NafarSpacing.md),
                PlacesBar(r),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}


class _InvitationTile extends StatelessWidget {
  const _InvitationTile(this.invitation);

  final StageInvitation invitation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final i = invitation;
    final surprise = i.kind == 'surprise';
    return Container(
      key: Key('invitation-${i.kind}-${i.recitalId}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.sm),
      padding: const EdgeInsets.all(NafarSpacing.lg),
      decoration: BoxDecoration(
        gradient: recitalGradient,
        borderRadius: BorderRadius.circular(NafarRadius.card),
        border: Border.all(color: NafarBrand.gold.withValues(alpha: surprise ? 0.9 : 0.45), width: 1.5),
      ),
      child: Row(children: <Widget>[
        Icon(surprise ? Icons.auto_awesome : (i.kind == 'cohost' ? Icons.handshake_outlined : Icons.mic_none),
            color: NafarBrand.gold),
        const SizedBox(width: NafarSpacing.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(i.kind == 'cohost' ? l10n.invitationCohost(i.hostName) : l10n.stageInviteTitle(i.hostName),
                style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w800)),
            Text(<String>[i.recitalTitle, if (surprise) l10n.surpriseFrom(i.surpriseFrom)].join(' · '),
                style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12.5)),
          ]),
        ),
        FilledButton(
          key: Key('invitation-open-${i.recitalId}'),
          style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
          onPressed: () => context.push(Routes.watchRecital(i.recitalId)),
          child: Text(l10n.invitationOpen),
        ),
      ]),
    );
  }
}
