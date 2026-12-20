import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/event.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/status_pill.dart';
import '../data/events_repository.dart';
import 'apply_sheet.dart';
import 'countdown.dart';
import 'event_status_l10n.dart';
import '../../notifications/presentation/remind_button.dart';
import 'tonight_panel.dart';

class EventDetailScreen extends ConsumerWidget {
  const EventDetailScreen({super.key, required this.eventId});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(eventDetailProvider(eventId));
    return Scaffold(
      appBar: AppBar(),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(
          error: e,
          onRetry: () => ref.invalidate(eventDetailProvider(eventId)),
        ),
        data: (event) => RefreshIndicator(
          onRefresh: () => ref.refresh(eventDetailProvider(eventId).future),
          child: _EventDetailBody(event: event),
        ),
      ),
    );
  }
}

class _EventDetailBody extends StatelessWidget {
  const _EventDetailBody({required this.event});

  final NafarEvent event;

  Future<void> _openApply(BuildContext context, SeatRequestMode mode) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ApplySheet(event: event, initialMode: mode),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final startsAt = event.startsAt;
    final hasPhysical = event.bookableVenues.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.all(NafarSpacing.lg),
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Text(event.title, style: theme.textTheme.headlineSmall),
            ),
            StatusPill(
              label: event.status.label(context),
              tone: event.status.tone,
            ),
          ],
        ),
        const SizedBox(height: NafarSpacing.md),
        Text(l10n.startsAt(Fmt.dateTime(context, startsAt))),
        if (event.registrationClosesAt != null)
          Text(
            l10n.registrationClosesAt(
              Fmt.dateTime(context, event.registrationClosesAt),
            ),
            style: const TextStyle(color: NafarColors.textMuted),
          ),
        if (event.statusReason != null &&
            (event.status == EventStatus.postponed ||
                event.status == EventStatus.cancelled)) ...<Widget>[
          const SizedBox(height: NafarSpacing.sm),
          Text(
            event.statusReason!,
            style: const TextStyle(color: NafarColors.textMuted),
          ),
        ],
        const SizedBox(height: NafarSpacing.lg),
        if (startsAt != null && event.status != EventStatus.cancelled)
          Countdown(target: startsAt),
        if (startsAt != null && event.status != EventStatus.cancelled && startsAt.isAfter(DateTime.now())) ...<Widget>[
          const SizedBox(height: NafarSpacing.sm),
          Align(alignment: AlignmentDirectional.centerStart, child: RemindButton(kind: 'event', id: event.id)),
        ],
        // The night: door status, fill, "do not come", where else to watch (from the day before).
        if (startsAt != null &&
            event.status != EventStatus.cancelled &&
            startsAt.difference(DateTime.now()).inHours < 36 &&
            DateTime.now().difference(startsAt).inHours < 12)
          TonightPanel(eventId: event.id),
        if (event.description != null &&
            event.description!.isNotEmpty) ...<Widget>[
          const SizedBox(height: NafarSpacing.lg),
          Text(event.description!),
        ],
        const SizedBox(height: NafarSpacing.xl),

        // ---- Participation ----
        if (event.isRegistrationOpen) ...<Widget>[
          Text(
            l10n.lotteryInfo,
            style: const TextStyle(color: NafarColors.textMuted),
          ),
          const SizedBox(height: NafarSpacing.md),
          if (hasPhysical)
            FilledButton.icon(
              icon: const Icon(Icons.event_seat_outlined),
              label: Text(l10n.seatRequestTitle),
              onPressed: () => _openApply(context, SeatRequestMode.site),
            )
          else if (event.venues.isNotEmpty)
            Text(
              l10n.noBookableVenue,
              style: const TextStyle(color: NafarColors.textMuted),
            ),
          const SizedBox(height: NafarSpacing.sm),
          if (event.remoteParticipationEnabled)
            OutlinedButton.icon(
              icon: const Icon(Icons.headphones_outlined),
              label: Text(l10n.applyRemote),
              onPressed: () => _openApply(context, SeatRequestMode.remote),
            ),
        ] else
          Text(
            l10n.registrationNotOpen,
            style: const TextStyle(color: NafarColors.textMuted),
          ),
        const SizedBox(height: NafarSpacing.sm),
        if (event.status != EventStatus.cancelled)
          TextButton.icon(
            icon: const Icon(Icons.podcasts_outlined),
            label: Text(l10n.followLive),
            onPressed: () => context.push(Routes.eventLive(event.id)),
          ),

        // ---- Venues ----
        if (event.venues.isNotEmpty) ...<Widget>[
          const SizedBox(height: NafarSpacing.xl),
          Text(l10n.venuesTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: NafarSpacing.sm),
          for (final v in event.venues)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.place_outlined,
                color: NafarColors.primary,
              ),
              title: Text(v.venue.name),
              subtitle: Text(
                '${v.venue.city} · ${v.venue.region}'
                '${_sessionSuffix(context, event.sessionOf(v))}\n'
                '${v.acceptsApplications ? l10n.approvedCapacity(v.approvedCapacity) : l10n.capacityPending}',
              ),
              isThreeLine: true,
            ),
        ],
      ],
    );
  }
}

/// " · Vendredi soir, 2 avr. 2027 20:00" when the venue belongs to a session.
String _sessionSuffix(BuildContext context, EventSession? s) =>
    s == null ? '' : ' · ${s.label}, ${Fmt.shortDateTime(context, s.startsAt)}';
