import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/config/app_config.dart';
import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../data/watch_repository.dart';
import 'watch_widgets.dart';

/// Link to a page of the app: the browser's own address on the web, the configured public
/// address on phones (null when there is none: the text is shared without a link).
String? appLink(String route) {
  final base = kIsWeb ? Uri.base.origin : AppConfig.publicAppUrl;
  if (base.isEmpty) return null;
  return '$base/#$route';
}

/// Share to WhatsApp, SMS or anywhere. Falls back to the clipboard where there is no share sheet.
Future<void> shareText(BuildContext context, List<String?> lines, {String? subject}) async {
  final text = <String>[for (final l in lines) if (l != null && l.isNotEmpty) l, 'NAFAR'].join('\n');
  final messenger = ScaffoldMessenger.of(context);
  final copied = context.l10n.watchLinkCopied;
  try {
    final r = await SharePlus.instance.share(ShareParams(text: text, subject: subject));
    if (r.status != ShareResultStatus.unavailable) return;
  } on Object {
    // no share sheet here (some desktop browsers): copy instead
  }
  await Clipboard.setData(ClipboardData(text: text));
  messenger.showSnackBar(SnackBar(content: Text(copied)));
}

/// Pick people by name, then [onInvite] tells them. [max]: how many can still be invited.
/// Returns how many were invited, or null when cancelled.
Future<int?> showInvitePeopleSheet(
  BuildContext context, {
  required String hint,
  required Future<int> Function(List<Person> people) onInvite,
  int? max,
  List<Person> already = const <Person>[],
}) =>
    showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _InviteSheet(hint: hint, onInvite: onInvite, max: max, already: already),
    );

class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet({required this.hint, required this.onInvite, this.max, this.already = const <Person>[]});

  final String hint;
  final Future<int> Function(List<Person>) onInvite;
  final int? max;
  final List<Person> already;

  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  final _field = TextEditingController();
  final _picked = <String, Person>{};
  List<Person> _found = const <Person>[];
  Timer? _debounce;
  bool _searching = false;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _changed(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(q.trim()));
  }

  Future<void> _search(String q) async {
    if (q.length < 2) {
      setState(() => _found = const <Person>[]);
      return;
    }
    setState(() => _searching = true);
    try {
      final found = await ref.read(watchRepositoryProvider).people(q);
      if (mounted && _field.text.trim() == q) setState(() => _found = found);
    } on Object catch (e) {
      if (mounted) setState(() => _error = watchError(context, e));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  bool get _full => widget.max != null && _picked.length >= widget.max!;

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final n = await widget.onInvite(_picked.values.toList());
      if (mounted) Navigator.of(context).pop(n);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = watchError(context, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final invited = {for (final p in widget.already) p.userId};
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: <Widget>[
              Text(l10n.inviteTitle, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: NafarSpacing.xs),
              Text(widget.hint, style: const TextStyle(color: NafarColors.textMuted, height: 1.4)),
              if (widget.max != null)
                Padding(
                  padding: const EdgeInsets.only(top: NafarSpacing.xs),
                  child: Text(l10n.inviteLeft(widget.max! - _picked.length),
                      key: const Key('invite-left'), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              if (widget.already.isNotEmpty) ...<Widget>[
                const SizedBox(height: NafarSpacing.sm),
                Text(l10n.inviteAlready(widget.already.map((p) => p.displayName).join(', ')),
                    style: const TextStyle(color: NafarColors.textMuted)),
              ],
              const SizedBox(height: NafarSpacing.md),
              TextField(
                key: const Key('invite-search'),
                controller: _field,
                autofocus: true,
                onChanged: _changed,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: l10n.inviteSearchHint,
                  suffixIcon: _searching
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                      : null,
                ),
              ),
              if (_picked.isNotEmpty) ...<Widget>[
                const SizedBox(height: NafarSpacing.sm),
                Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                  for (final p in _picked.values)
                    InputChip(
                      key: Key('invite-picked-${p.userId}'),
                      label: Text(p.displayName),
                      onDeleted: () => setState(() => _picked.remove(p.userId)),
                    ),
                ]),
              ],
              const SizedBox(height: NafarSpacing.sm),
              Flexible(
                child: ListView(shrinkWrap: true, children: <Widget>[
                  if (!_searching && _field.text.trim().length >= 2 && _found.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(NafarSpacing.md),
                      child: Text(l10n.inviteNoOne, style: const TextStyle(color: NafarColors.textMuted)),
                    ),
                  for (final p in _found)
                    CheckboxListTile(
                      key: Key('invite-person-${p.userId}'),
                      value: _picked.containsKey(p.userId) || invited.contains(p.userId),
                      onChanged: invited.contains(p.userId) || (_full && !_picked.containsKey(p.userId))
                          ? null
                          : (on) => setState(() => on == true ? _picked[p.userId] = p : _picked.remove(p.userId)),
                      secondary: InitialsAvatar(p.displayName, size: 36, ring: false),
                      title: Text(p.displayName),
                      subtitle: p.region.isEmpty ? null : Text(p.region),
                    ),
                ]),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: NafarSpacing.sm),
                  child: Text(_error!, style: const TextStyle(color: NafarColors.danger)),
                ),
              const SizedBox(height: NafarSpacing.md),
              FilledButton.icon(
                key: const Key('invite-send'),
                icon: const Icon(Icons.send_outlined),
                onPressed: _picked.isEmpty || _sending ? null : _send,
                label: Text(l10n.inviteSend(_picked.length)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Share a recital: its title, host, time, link and (for the host of an invite-only one) its code.
Future<void> shareRecital(BuildContext context, Recital r) {
  final l10n = context.l10n;
  final when = r.onAir ? l10n.shareRecitalNow : l10n.shareRecitalAt(Fmt.shortDateTime(context, r.scheduledAt));
  return shareText(context, <String?>[
    '${r.title} · ${l10n.recitalHostedBy(r.hostName)}',
    when,
    appLink(Routes.watchRecital(r.id)),
    if (r.inviteCode != null) l10n.shareCode(r.inviteCode!),
  ], subject: r.title);
}

/// The host invites up to five people by name to a recital.
Future<void> inviteToRecital(BuildContext context, WidgetRef ref, Recital r) async {
  final l10n = context.l10n;
  final repo = ref.read(watchRepositoryProvider);
  final messenger = ScaffoldMessenger.of(context);
  RecitalGuests current;
  try {
    current = await repo.guests(r.id);
  } on Object catch (e) {
    if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(watchError(context, e))));
    return;
  }
  if (!context.mounted) return;
  if (current.left <= 0) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.inviteFull(current.limit))));
    return;
  }
  final n = await showInvitePeopleSheet(
    context,
    hint: l10n.inviteLiveHint(current.limit),
    max: current.left,
    already: current.guests,
    onInvite: (people) async {
      final after = await repo.inviteGuests(r.id, <String>[for (final p in people) p.userId]);
      return after.guests.length - current.guests.length;
    },
  );
  if (n != null && n > 0) messenger.showSnackBar(SnackBar(content: Text(l10n.inviteSent(n))));
}

/// Share a talent's page.
Future<void> shareCreator(BuildContext context, Creator c) => shareText(
    context, <String?>[context.l10n.shareCreator(c.displayName), appLink(Routes.watchCreator(c.userId))],
    subject: c.displayName);
