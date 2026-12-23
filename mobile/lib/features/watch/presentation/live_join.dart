import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import 'live_chat.dart';
import 'watch_widgets.dart';

/// Someone watching asks to join the live (on screen, with camera and microphone). The host
/// accepts or not. Shown only when the host takes requests.
class JoinButton extends StatelessWidget {
  const JoinButton({super.key, required this.recital, required this.onAsk});

  final Recital recital;
  final void Function({required bool forMinor}) onAsk;

  @override
  Widget build(BuildContext context) {
    final r = recital;
    if (r.speakPolicy != SpeakPolicy.request || r.mySpeakStatus != null) return const SizedBox.shrink();
    return FilledButton.icon(
      key: const Key('live-join'),
      style: FilledButton.styleFrom(
        backgroundColor: NafarBrand.gold,
        foregroundColor: NafarBrand.navy,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: const TextStyle(fontFamily: 'Manrope', fontWeight: FontWeight.w800),
      ),
      icon: const Icon(Icons.person_add_alt_1, size: 20),
      label: Text(context.l10n.liveJoinShort),
      onPressed: () async {
        final minor = await askToJoin(context);
        if (minor != null) onAsk(forMinor: minor);
      },
    );
  }
}

/// My request is waiting for the host's answer: said in words, with a way to take it back.
class JoinPending extends StatelessWidget {
  const JoinPending({super.key = const Key('live-join-pending'), required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(NafarSpacing.md, 0, NafarSpacing.md, NafarSpacing.xs),
        padding: const EdgeInsetsDirectional.only(start: 14),
        decoration: BoxDecoration(color: const Color(0xCC081A24), borderRadius: BorderRadius.circular(18)),
        child: Row(children: <Widget>[
          const Icon(Icons.hourglass_top, size: 18, color: NafarBrand.gold),
          const SizedBox(width: NafarSpacing.sm),
          Expanded(
            child: Text(context.l10n.liveJoinWaiting,
                style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700, fontSize: 13)),
          ),
          TextButton(
            key: const Key('live-join-cancel'),
            style: TextButton.styleFrom(foregroundColor: NafarColors.onStageMuted),
            onPressed: onCancel,
            child: Text(context.l10n.cancel),
          ),
        ]),
      );
}

/// One tap to ask; a second choice for a parent (the child is heard, never seen). Null: closed.
Future<bool?> askToJoin(BuildContext context) => showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final l10n = ctx.l10n;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
            child:
                Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              Text(l10n.liveJoinAskTitle, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: NafarSpacing.sm),
              Text(l10n.liveJoinAskHint, style: const TextStyle(color: NafarColors.textMuted, height: 1.4)),
              const SizedBox(height: NafarSpacing.lg),
              FilledButton.icon(
                key: const Key('live-join-send'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                icon: const Icon(Icons.person_add_alt_1),
                onPressed: () => Navigator.of(ctx).pop(false),
                label: Text(l10n.liveJoinAsk),
              ),
              const SizedBox(height: NafarSpacing.xs),
              TextButton(
                key: const Key('live-join-child'),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.liveJoinChild, textAlign: TextAlign.center),
              ),
            ]),
          ),
        );
      },
    );

/// For the host and moderators: someone asks to join. Their name and the answer, in one tap; a tap
/// on the name opens the whole list.
class JoinRequestBanner extends ConsumerWidget {
  const JoinRequestBanner({super.key, required this.recitalId});

  final String recitalId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(recitalControllerProvider(recitalId));
    final ctrl = ref.read(recitalControllerProvider(recitalId).notifier);
    final pending = s.requests.where((x) => x.status == SpeakStatus.pending).toList();
    if (pending.isEmpty) return const SizedBox.shrink();
    final first = pending.first;
    return Container(
      key: const Key('live-join-banner'),
      margin: const EdgeInsets.fromLTRB(NafarSpacing.md, NafarSpacing.sm, NafarSpacing.md, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(color: NafarBrand.gold, borderRadius: BorderRadius.circular(18)),
      child: Row(children: <Widget>[
        Expanded(
          child: InkWell(
            key: const Key('live-join-requests'),
            onTap: () => showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              builder: (_) => JoinRequestsSheet(recitalId: recitalId),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(l10n.liveJoinWants(first.displayName),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: NafarBrand.navy, fontWeight: FontWeight.w800, height: 1.2)),
              if (first.forMinor || pending.length > 1)
                Text(
                    <String>[
                      if (first.forMinor) l10n.recitalForChild,
                      if (pending.length > 1) l10n.liveJoinCount(pending.length),
                    ].join(' · '),
                    style: const TextStyle(color: NafarBrand.navy, fontSize: 12)),
            ]),
          ),
        ),
        const SizedBox(width: NafarSpacing.sm),
        FilledButton(
          key: const Key('live-join-yes'),
          style: FilledButton.styleFrom(
              backgroundColor: NafarBrand.emerald,
              foregroundColor: NafarBrand.ivory,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 14)),
          onPressed: () => ctrl.decide(first, 'accept'),
          child: Text(l10n.regieAccept),
        ),
        IconButton(
          key: const Key('live-join-no'),
          tooltip: l10n.regieRefuse,
          color: NafarBrand.navy,
          icon: const Icon(Icons.close),
          onPressed: () => ctrl.decide(first, 'refuse'),
        ),
      ]),
    );
  }
}

/// Who asks to join, with Accept and Refuse; and who is already on screen.
class JoinRequestsSheet extends ConsumerWidget {
  const JoinRequestsSheet({super.key, required this.recitalId});

  final String recitalId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(recitalControllerProvider(recitalId));
    final ctrl = ref.read(recitalControllerProvider(recitalId).notifier);
    final pending = s.requests.where((x) => x.status == SpeakStatus.pending).toList();
    final onStage = s.onStage;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
        children: <Widget>[
          Text(l10n.liveJoinTitle, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: NafarSpacing.sm),
          if (pending.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: NafarSpacing.md),
              child: Text(l10n.liveJoinNone, style: const TextStyle(color: NafarColors.textMuted)),
            ),
          for (final sp in pending)
            ListTile(
              key: Key('live-join-row-${sp.id}'),
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: chatColorFor(sp.displayName),
                child: Text(sp.displayName.isEmpty ? '?' : sp.displayName.characters.first.toUpperCase(),
                    style: const TextStyle(color: NafarBrand.navy, fontWeight: FontWeight.w900)),
              ),
              title: Text(sp.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(<String>[
                if (sp.region.isNotEmpty) sp.region,
                if (sp.forMinor) l10n.recitalForChild,
                if (sp.note.isNotEmpty) '« ${sp.note} »',
              ].join(' · ')),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                IconButton.filled(
                  key: Key('live-join-accept-${sp.id}'),
                  tooltip: l10n.regieAccept,
                  style: IconButton.styleFrom(backgroundColor: NafarBrand.emerald, foregroundColor: NafarBrand.ivory),
                  icon: const Icon(Icons.check),
                  onPressed: () => ctrl.decide(sp, 'accept'),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: Key('live-join-refuse-${sp.id}'),
                  tooltip: l10n.regieRefuse,
                  icon: const Icon(Icons.close, color: NafarColors.danger),
                  onPressed: () => ctrl.decide(sp, 'refuse'),
                ),
              ]),
            ),
          if (onStage.isNotEmpty) ...<Widget>[
            const Divider(height: NafarSpacing.xl),
            Text(l10n.liveJoinOnStage, style: Theme.of(context).textTheme.titleSmall),
            for (final sp in onStage)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: InitialsAvatar(sp.displayName, size: 36),
                title: Text(sp.displayName),
                trailing: IconButton(
                  key: Key('live-join-remove-${sp.id}'),
                  tooltip: l10n.regieRemove,
                  icon: const Icon(Icons.logout),
                  onPressed: () => ctrl.decide(sp, 'remove'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
