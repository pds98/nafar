import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/ticket.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/status_pill.dart';
import '../data/tickets_repository.dart';
import 'ticket_status_l10n.dart';

/// Shows a ticket QR code. Works offline from the cached ticket list.
class TicketDetailScreen extends ConsumerWidget {
  const TicketDetailScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final snap = ref.watch(ticketsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.ticketsTitle)),
      body: snap.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            ErrorView(error: e, onRetry: () => ref.invalidate(ticketsProvider)),
        data: (s) {
          final matches = s.tickets.where((t) => t.id == ticketId);
          if (matches.isEmpty) {
            return Center(
              child: Text(l10n.ticketsEmpty, textAlign: TextAlign.center),
            );
          }
          return TicketQrView(ticket: matches.first);
        },
      ),
    );
  }
}

class TicketQrView extends StatelessWidget {
  const TicketQrView({super.key, required this.ticket});

  final Ticket ticket;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final usable = ticket.status == TicketStatus.valid;
    return ListView(
      padding: const EdgeInsets.all(NafarSpacing.xl),
      children: <Widget>[
        Center(
          child: StatusPill(
            label: ticket.status.label(context),
            tone: ticket.status.tone,
          ),
        ),
        const SizedBox(height: NafarSpacing.lg),
        Center(
          child: Opacity(
            opacity: usable ? 1 : 0.25,
            child: Container(
              // QR codes need a quiet zone and high contrast: always black on white.
              padding: const EdgeInsets.all(NafarSpacing.lg),
              decoration: BoxDecoration(
                color: NafarColors.white,
                borderRadius: BorderRadius.circular(NafarRadius.lg),
                border: Border.all(color: NafarColors.border),
              ),
              child: QrImageView(
                data: ticket.qrPayload,
                version: QrVersions.auto,
                size: 260,
                backgroundColor: NafarColors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                semanticsLabel: l10n.ticketSeat(ticket.seatIndex),
              ),
            ),
          ),
        ),
        const SizedBox(height: NafarSpacing.lg),
        Text(
          l10n.ticketSeat(ticket.seatIndex),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (usable && ticket.arrivalGate != null && ticket.arrivalFrom != null) ...<Widget>[
          const SizedBox(height: NafarSpacing.md),
          Container(
            key: const Key('ticket-arrival'),
            padding: const EdgeInsets.all(NafarSpacing.lg),
            decoration: BoxDecoration(
              color: NafarColors.sand100,
              borderRadius: BorderRadius.circular(NafarRadius.lg),
            ),
            child: Column(children: <Widget>[
              Text(l10n.ticketArrivalTitle, style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Text(
                l10n.ticketArrival(
                  ticket.arrivalGate!,
                  MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(ticket.arrivalFrom!.toLocal())),
                  ticket.arrivalUntil == null
                      ? ''
                      : MaterialLocalizations.of(context)
                          .formatTimeOfDay(TimeOfDay.fromDateTime(ticket.arrivalUntil!.toLocal())),
                ),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(l10n.ticketArrivalHint,
                  textAlign: TextAlign.center, style: const TextStyle(color: NafarColors.textMuted)),
            ]),
          ),
        ],
        const SizedBox(height: NafarSpacing.sm),
        Text(
          l10n.ticketShowAtEntrance,
          textAlign: TextAlign.center,
          style: const TextStyle(color: NafarColors.textMuted),
        ),
        if (usable && ticket.backupCode != null) ...<Widget>[
          const SizedBox(height: NafarSpacing.xl),
          Text(
            l10n.ticketBackupCode,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: NafarSpacing.xs),
          SelectableText(
            ticket.backupCode!,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: Theme.of(context)
                .textTheme
                .headlineMedium
                ?.copyWith(letterSpacing: 3, fontFeatures: const [
              FontFeature.tabularFigures(),
            ]),
          ),
          const SizedBox(height: NafarSpacing.sm),
          Text(
            l10n.ticketBackupCodeHint,
            textAlign: TextAlign.center,
            style: const TextStyle(color: NafarColors.textMuted),
          ),
        ],
      ],
    );
  }
}
