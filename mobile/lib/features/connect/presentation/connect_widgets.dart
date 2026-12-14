import 'package:flutter/material.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/connect.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/status_pill.dart';

/// Native names: a room's language is shown in its own language.
const connectLanguageNames = <String, String>{
  'fr': 'Français',
  'en': 'English',
  'ar': 'العربية',
  'wo': 'Wolof',
};

String roomKindLabel(BuildContext context, RoomKind k) {
  final l10n = context.l10n;
  return switch (k) {
    RoomKind.family => l10n.connectKindFamily,
    RoomKind.regional => l10n.connectKindRegional,
    RoomKind.community => l10n.connectKindCommunity,
  };
}

IconData roomKindIcon(RoomKind k) => switch (k) {
      RoomKind.family => Icons.family_restroom_outlined,
      RoomKind.regional => Icons.place_outlined,
      RoomKind.community => Icons.groups_outlined,
    };

String reasonLabel(BuildContext context, String reason) {
  final l10n = context.l10n;
  return switch (reason) {
    'spam' => l10n.connectReasonSpam,
    'harassment' => l10n.connectReasonHarassment,
    'hate' => l10n.connectReasonHate,
    'inappropriate' => l10n.connectReasonInappropriate,
    'minor_safety' => l10n.connectReasonMinor,
    _ => l10n.connectReasonOther,
  };
}

/// Connect error codes first, then the app-wide messages.
String connectError(BuildContext context, Object error) {
  final l10n = context.l10n;
  return switch (ApiException.from(error).code) {
    'room_not_found' => l10n.connectErrCode,
    'room_full' => l10n.connectErrFull,
    'room_suspended' => l10n.connectErrSuspended,
    'awaiting_review' => l10n.connectErrAwaiting,
    'recitation_in_progress' => l10n.connectErrRecitation,
    'room_busy' => l10n.connectErrBusy,
    'too_many_rooms' => l10n.connectErrTooMany,
    'connect_banned' => l10n.connectErrBanned,
    _ => errorMessage(context, error),
  };
}

class ConnectErrorText extends StatelessWidget {
  const ConnectErrorText(this.error, {super.key});

  final Object error;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: NafarSpacing.md),
        child: Text(connectError(context, error),
            key: const Key('connect-error'),
            style: const TextStyle(color: NafarColors.danger)),
      );
}

/// Asks why; returns the reason, or null when cancelled.
Future<String?> pickReportReason(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            ListTile(
              title: Text(ctx.l10n.connectReportTitle,
                  style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final r in reportReasons)
              ListTile(
                key: Key('connect-reason-$r'),
                leading: Icon(r == 'minor_safety'
                    ? Icons.child_care_outlined
                    : Icons.flag_outlined),
                title: Text(reasonLabel(ctx, r)),
                onTap: () => Navigator.of(ctx).pop(r),
              ),
          ],
        ),
      ),
    );

class RoomCard extends StatelessWidget {
  const RoomCard({super.key, required this.room, required this.onTap});

  final Room room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = room;
    return Card(
      key: Key('connect-room-${r.id}'),
      margin: const EdgeInsets.only(bottom: NafarSpacing.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(NafarRadius.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(NafarSpacing.lg),
          child: Row(children: <Widget>[
            CircleAvatar(
              backgroundColor: NafarColors.surfaceAlt,
              foregroundColor: NafarColors.primary,
              child: Icon(roomKindIcon(r.kind)),
            ),
            const SizedBox(width: NafarSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(r.name, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: NafarSpacing.xs),
                  Text(
                    <String>[
                      roomKindLabel(context, r.kind),
                      if (r.region != null && r.region!.isNotEmpty) r.region!,
                      connectLanguageNames[r.language] ?? r.language,
                    ].join(' · '),
                    style: const TextStyle(color: NafarColors.textMuted),
                  ),
                ],
              ),
            ),
            if (r.liveNow)
              StatusPill(label: l10n.connectLiveNow, tone: PillTone.danger)
            else if (r.isPrivate)
              StatusPill(label: l10n.connectPrivatePill),
          ]),
        ),
      ),
    );
  }
}
