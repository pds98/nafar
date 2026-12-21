import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import 'live_chat.dart';
import 'watch_widgets.dart';

/// The round Light button of a live: each tap sends lights that twinkle on everyone's screen.
class LightButton extends StatefulWidget {
  const LightButton({super.key = const Key('live-light'), required this.onTap, this.lit = false});

  final VoidCallback onTap;
  final bool lit;

  @override
  State<LightButton> createState() => _LightButtonState();
}

class _LightButtonState extends State<LightButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: context.l10n.liveSendLight,
        child: GestureDetector(
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _down ? 0.86 : 1,
            duration: const Duration(milliseconds: 110),
            child: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const RadialGradient(colors: <Color>[Color(0xFFFFF1C9), NafarBrand.gold]),
                boxShadow: <BoxShadow>[
                  BoxShadow(color: NafarBrand.gold.withValues(alpha: widget.lit ? 0.75 : 0.45), blurRadius: 18),
                ],
              ),
              child: const Icon(Icons.auto_awesome, color: NafarBrand.navy, size: 26),
            ),
          ),
        ),
      );
}

/// Someone watching asks to join the live (on screen, with camera and microphone). The host
/// accepts or not. Shown only when the host takes requests.
class JoinButton extends ConsumerWidget {
  const JoinButton({super.key, required this.recital});

  final Recital recital;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final r = recital;
    final ctrl = ref.read(recitalControllerProvider(r.id).notifier);
    if (r.mySpeakStatus == SpeakStatus.pending) {
      return Tooltip(
        message: l10n.liveJoinSent,
        child: IconButton.filledTonal(
          key: const Key('live-join-pending'),
          onPressed: ctrl.stopSpeaking, // a second tap takes the request back
          icon: const Icon(Icons.hourglass_top),
        ),
      );
    }
    if (r.speakPolicy != SpeakPolicy.request || r.mySpeakStatus == SpeakStatus.invited) {
      return const SizedBox.shrink();
    }
    return IconButton.filledTonal(
      key: const Key('live-join'),
      tooltip: l10n.liveJoinAsk,
      icon: const Icon(Icons.person_add_alt_1),
      onPressed: () => askToJoin(context, ctrl),
    );
  }
}

/// The sheet to ask the host to join: a short word, and whether it is for a child.
Future<void> askToJoin(BuildContext context, RecitalController ctrl) async {
  final ask = await showModalBottomSheet<({String note, bool child})>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _AskToJoinSheet(),
  );
  if (ask != null) await ctrl.askToSpeak(note: ask.note, forMinor: ask.child);
}

class _AskToJoinSheet extends StatefulWidget {
  const _AskToJoinSheet();

  @override
  State<_AskToJoinSheet> createState() => _AskToJoinSheetState();
}

class _AskToJoinSheetState extends State<_AskToJoinSheet> {
  final _note = TextEditingController();
  bool _child = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xl, NafarSpacing.gutter,
          MediaQuery.of(context).viewInsets.bottom + NafarSpacing.xl),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Text(l10n.liveJoinAskTitle, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: NafarSpacing.sm),
        Text(l10n.liveJoinAskHint, style: const TextStyle(color: NafarColors.textMuted, height: 1.4)),
        const SizedBox(height: NafarSpacing.md),
        TextField(
            key: const Key('live-join-note'),
            controller: _note,
            maxLength: 200,
            decoration: InputDecoration(labelText: l10n.recitalAskNote)),
        CheckboxListTile(
          key: const Key('live-join-child'),
          contentPadding: EdgeInsets.zero,
          value: _child,
          onChanged: (v) => setState(() => _child = v ?? false),
          title: Text(l10n.recitalForChild),
        ),
        const SizedBox(height: NafarSpacing.md),
        FilledButton.icon(
            key: const Key('live-join-send'),
            icon: const Icon(Icons.person_add_alt_1),
            onPressed: () => Navigator.of(context).pop((note: _note.text.trim(), child: _child)),
            label: Text(l10n.liveJoinAsk)),
      ]),
    );
  }
}

/// For the host, over the live: "2 demandes", opening the list to accept or refuse.
class JoinRequestsChip extends ConsumerWidget {
  const JoinRequestsChip({super.key, required this.recitalId, required this.count});

  final String recitalId;
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ActionChip(
        key: const Key('live-join-requests'),
        backgroundColor: NafarBrand.gold,
        side: BorderSide.none,
        avatar: const Icon(Icons.front_hand, size: 18, color: NafarBrand.navy),
        label: Text(context.l10n.liveJoinCount(count),
            style: const TextStyle(color: NafarBrand.navy, fontWeight: FontWeight.w800)),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (_) => JoinRequestsSheet(recitalId: recitalId),
        ),
      );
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
