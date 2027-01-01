import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/connect.dart';
import '../../../core/theme/tokens.dart';
import '../../settings/presentation/block.dart';
import '../application/connect_controller.dart';
import '../../../core/router/routes.dart';
import '../../watch/presentation/share_invite.dart';
import '../data/connect_repository.dart';
import 'connect_screen.dart';
import 'connect_widgets.dart';

/// One room: its lives, then its messages (newest first, by time only).
class RoomScreen extends ConsumerWidget {
  const RoomScreen({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(roomControllerProvider(roomId));
    final ctrl = ref.read(roomControllerProvider(roomId).notifier);
    final room = s.room;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(room?.name ?? ''),
        actions: <Widget>[
          if (room != null && room.active && _canInvite(room))
            IconButton(
              key: const Key('connect-room-invite'),
              tooltip: l10n.inviteAction,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              onPressed: () => _invite(context, ref, room),
            ),
          if (room != null && room.active && (!room.isPrivate || room.inviteCode != null))
            IconButton(
              key: const Key('connect-room-share'),
              tooltip: l10n.shareAction,
              icon: const Icon(Icons.ios_share),
              onPressed: () => shareText(context, <String?>[
                l10n.shareRoom(room.name),
                appLink(Routes.connectRoom(room.id)),
                if (room.inviteCode != null) l10n.shareCode(room.inviteCode!),
              ], subject: room.name),
            ),
          if (room != null && room.isMember && room.myRole != MemberRole.owner)
            PopupMenuButton<String>(
              key: const Key('connect-room-menu'),
              onSelected: (v) async {
                if (v == 'leave') {
                  final ok = await _confirm(context, l10n.connectLeaveConfirm);
                  if (ok && await ctrl.leave() && context.mounted) {
                    context.pop();
                  }
                } else if (v == 'report') {
                  await _report(context, ctrl, 'room', roomId);
                }
              },
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                PopupMenuItem<String>(
                    value: 'report', child: Text(l10n.connectReport)),
                PopupMenuItem<String>(
                    value: 'leave', child: Text(l10n.connectLeave)),
              ],
            ),
        ],
      ),
      body: s.loading && room == null
          ? const Center(child: CircularProgressIndicator())
          : room == null
              ? Center(
                  child: ConnectErrorText(s.error ?? const ApiException(message: '', statusCode: 404)))
              : RefreshIndicator(
                  onRefresh: ctrl.load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                        NafarSpacing.gutter,
                        NafarSpacing.md,
                        NafarSpacing.gutter,
                        NafarSpacing.xxxl),
                    children: <Widget>[
                      Text(
                        <String>[
                          roomKindLabel(context, room.kind),
                          if (room.region != null && room.region!.isNotEmpty)
                            room.region!,
                          l10n.connectMembers(room.memberCount),
                        ].join(' · '),
                        style: const TextStyle(color: NafarColors.textMuted),
                      ),
                      if (room.description.isNotEmpty) ...<Widget>[
                        const SizedBox(height: NafarSpacing.sm),
                        Text(room.description),
                      ],
                      if (!room.active)
                        Padding(
                          padding: const EdgeInsets.only(top: NafarSpacing.md),
                          child: Text(l10n.connectSuspended(room.statusReason),
                              key: const Key('connect-room-suspended'),
                              style:
                                  const TextStyle(color: NafarColors.danger)),
                        ),
                      if (room.inviteCode != null) ...<Widget>[
                        const SizedBox(height: NafarSpacing.md),
                        _InviteCode(code: room.inviteCode!),
                      ],
                      if (s.error != null) ConnectErrorText(s.error!),
                      if (!room.isMember && room.active) ...<Widget>[
                        const SizedBox(height: NafarSpacing.lg),
                        FilledButton(
                          key: const Key('connect-room-join'),
                          onPressed: ctrl.join,
                          child: Text(l10n.connectJoinRoom),
                        ),
                      ],
                      const SizedBox(height: NafarSpacing.xl),
                      Row(children: <Widget>[
                        Expanded(
                            child: Text(l10n.connectLives,
                                style: text.titleMedium)),
                        if (room.canHost)
                          TextButton.icon(
                            key: const Key('connect-plan-live'),
                            icon: const Icon(Icons.podcasts_outlined),
                            label: Text(l10n.connectPlanLive),
                            onPressed: () => showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              builder: (_) => _PlanLiveSheet(roomId: roomId),
                            ),
                          ),
                      ]),
                      const SizedBox(height: NafarSpacing.sm),
                      if (s.lives.isEmpty)
                        Text(l10n.connectNoRoomLive,
                            style:
                                const TextStyle(color: NafarColors.textMuted)),
                      for (final l in s.lives)
                        LiveTile(live: l, showRoom: false),
                      const SizedBox(height: NafarSpacing.xl),
                      Text(l10n.connectPosts, style: text.titleMedium),
                      const SizedBox(height: NafarSpacing.sm),
                      if (room.isMember && room.active)
                        _Composer(roomId: roomId),
                      if (s.posts.isEmpty)
                        Text(l10n.connectNoPost,
                            key: const Key('connect-no-post'),
                            style:
                                const TextStyle(color: NafarColors.textMuted)),
                      for (final p in s.posts)
                        _PostCard(post: p, room: room, roomId: roomId),
                    ],
                  ),
                ),
    );
  }
}

Future<bool> _confirm(BuildContext context, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(message),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel)),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(MaterialLocalizations.of(ctx).okButtonLabel)),
        ],
      ),
    ) ??
    false;

Future<void> _report(BuildContext context, RoomController ctrl,
    String targetType, String targetId) async {
  final reason = await pickReportReason(context);
  if (reason == null) return;
  final ok = await ctrl.report(targetType, targetId, reason);
  if (ok && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.connectReportSent)));
  }
}

/// Members of a public room or of a family invite; in another private room, its moderators.
bool _canInvite(Room room) =>
    room.isMember &&
    (!room.isPrivate ||
        room.kind == RoomKind.family ||
        room.myRole == MemberRole.owner ||
        room.myRole == MemberRole.moderator);

Future<void> _invite(BuildContext context, WidgetRef ref, Room room) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final n = await showInvitePeopleSheet(
    context,
    hint: l10n.inviteRoomHint,
    onInvite: (people) =>
        ref.read(connectRepositoryProvider).invitePeople(room.id, <String>[for (final p in people) p.userId]),
  );
  if (n != null) messenger.showSnackBar(SnackBar(content: Text(l10n.inviteSent(n))));
}

class _InviteCode extends StatelessWidget {
  const _InviteCode({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      key: const Key('connect-invite-code'),
      padding: const EdgeInsets.symmetric(
          horizontal: NafarSpacing.lg, vertical: NafarSpacing.sm),
      decoration: BoxDecoration(
        color: NafarColors.surfaceAlt,
        borderRadius: BorderRadius.circular(NafarRadius.card),
      ),
      child: Row(children: <Widget>[
        const Icon(Icons.vpn_key_outlined, color: NafarColors.primary),
        const SizedBox(width: NafarSpacing.md),
        Expanded(child: SelectableText(l10n.connectInviteCode(code))),
        IconButton(
          tooltip: l10n.connectCodeCopied,
          icon: const Icon(Icons.copy_outlined),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(l10n.connectCodeCopied)));
            }
          },
        ),
      ]),
    );
  }
}

class _Composer extends ConsumerStatefulWidget {
  const _Composer({required this.roomId});

  final String roomId;

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  final _body = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    final ok = await ref
        .read(roomControllerProvider(widget.roomId).notifier)
        .write(_body.text.trim());
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) _body.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Row(children: <Widget>[
        Expanded(
          child: TextField(
            key: const Key('connect-post-field'),
            controller: _body,
            maxLength: 1000,
            minLines: 1,
            maxLines: 4,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(hintText: l10n.connectWrite),
          ),
        ),
        IconButton(
          key: const Key('connect-post-send'),
          tooltip: l10n.connectSend,
          icon: const Icon(Icons.send),
          onPressed: _busy || _body.text.trim().isEmpty ? null : _send,
        ),
      ]),
    );
  }
}

class _PostCard extends ConsumerWidget {
  const _PostCard(
      {required this.post, required this.room, required this.roomId});

  final Post post;
  final Room room;
  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final ctrl = ref.read(roomControllerProvider(roomId).notifier);
    final p = post;
    return Card(
      key: Key('connect-post-${p.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            NafarSpacing.lg, NafarSpacing.md, NafarSpacing.xs, NafarSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(children: <Widget>[
              Expanded(
                child: Text(
                  '${p.authorName} · ${Fmt.shortDateTime(context, p.createdAt)}',
                  style: const TextStyle(color: NafarColors.textMuted),
                ),
              ),
              PopupMenuButton<String>(
                key: Key('connect-post-menu-${p.id}'),
                onSelected: (v) async {
                  switch (v) {
                    case 'report':
                      await _report(context, ctrl, 'post', p.id);
                    case 'block':
                      if (await confirmBlock(context, ref, p.authorId, p.authorName)) await ctrl.load();
                    case 'delete':
                      await ctrl.deletePost(p.id);
                    case 'remove':
                      await ctrl.removePost(p.id);
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  if (!p.mine)
                    PopupMenuItem<String>(
                        value: 'report', child: Text(l10n.connectReport)),
                  if (!p.mine && p.authorId.isNotEmpty)
                    PopupMenuItem<String>(
                        value: 'block', child: Text(l10n.blockAction)),
                  if (p.mine)
                    PopupMenuItem<String>(
                        value: 'delete', child: Text(l10n.connectDelete)),
                  if (!p.mine && room.isModerator)
                    PopupMenuItem<String>(
                        value: 'remove', child: Text(l10n.connectRemove)),
                ],
              ),
            ]),
            Text(p.body),
            if (p.hidden)
              Padding(
                padding: const EdgeInsets.only(top: NafarSpacing.xs),
                child: Text(l10n.connectPostHidden,
                    style: const TextStyle(color: NafarColors.warning)),
              ),
            if (!p.hidden)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: Key('connect-like-${p.id}'),
                  icon: Icon(
                      p.likedByMe ? Icons.favorite : Icons.favorite_border),
                  label: Text(p.likes > 0 ? '${p.likes}' : l10n.connectLike),
                  onPressed: room.isMember ? () => ctrl.toggleLike(p) : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlanLiveSheet extends ConsumerStatefulWidget {
  const _PlanLiveSheet({required this.roomId});

  final String roomId;

  @override
  ConsumerState<_PlanLiveSheet> createState() => _PlanLiveSheetState();
}

class _PlanLiveSheetState extends ConsumerState<_PlanLiveSheet> {
  final _title = TextEditingController();
  int _when = 0; // 0 now, 1 in an hour, 2 tomorrow
  bool _child = false;
  bool _consent = false;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _plan() async {
    setState(() => _busy = true);
    final now = DateTime.now();
    final at = switch (_when) {
      1 => now.add(const Duration(hours: 1)),
      2 => now.add(const Duration(days: 1)),
      _ => now,
    };
    final ok = await ref
        .read(roomControllerProvider(widget.roomId).notifier)
        .planLive(title: _title.text.trim(), at: at, featuresMinor: _child);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = ref.watch(roomControllerProvider(widget.roomId)).error;
    final ok =
        !_busy && _title.text.trim().length >= 3 && (!_child || _consent);
    return Padding(
      padding: EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.lg,
          NafarSpacing.gutter, MediaQuery.viewInsetsOf(context).bottom + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(l10n.connectPlanLive,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: NafarSpacing.md),
            TextField(
              key: const Key('connect-live-title'),
              controller: _title,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: l10n.connectLiveTitle),
            ),
            Text(l10n.connectWhen),
            const SizedBox(height: NafarSpacing.xs),
            Wrap(spacing: NafarSpacing.sm, children: <Widget>[
              for (final (i, label) in <(int, String)>[
                (0, l10n.connectWhenNow),
                (1, l10n.connectWhenHour),
                (2, l10n.connectWhenTomorrow),
              ])
                ChoiceChip(
                  key: Key('connect-when-$i'),
                  label: Text(label),
                  selected: _when == i,
                  onSelected: (_) => setState(() => _when = i),
                ),
            ]),
            SwitchListTile(
              key: const Key('connect-child'),
              contentPadding: EdgeInsets.zero,
              value: _child,
              onChanged: (v) => setState(() {
                _child = v;
                if (!v) _consent = false;
              }),
              title: Text(l10n.connectChildAppears),
            ),
            if (_child)
              CheckboxListTile(
                key: const Key('connect-child-consent'),
                contentPadding: EdgeInsets.zero,
                value: _consent,
                onChanged: (v) => setState(() => _consent = v ?? false),
                title: Text(l10n.connectChildConsent),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            Text(l10n.connectNotRecorded,
                style: const TextStyle(color: NafarColors.textMuted)),
            if (error != null) ConnectErrorText(error),
            const SizedBox(height: NafarSpacing.lg),
            FilledButton(
              key: const Key('connect-live-plan'),
              onPressed: ok ? _plan : null,
              child: Text(l10n.connectPlan),
            ),
          ],
        ),
      ),
    );
  }
}
