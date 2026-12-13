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
import '../../events/data/events_repository.dart';
import '../data/tickets_repository.dart';
import 'ticket_status_l10n.dart';

class TicketsScreen extends ConsumerWidget {
  const TicketsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final snapshot = ref.watch(ticketsProvider);
    final titles = <String, String>{
      for (final e
          in ref.watch(eventsListProvider).valueOrNull ?? const <NafarEvent>[])
        e.id: e.title,
    };

    return Scaffold(
      appBar: AppBar(title: Text(l10n.ticketsTitle)),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(ticketsProvider.future),
        child: snapshot.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: <Widget>[
              ErrorView(
                error: e,
                onRetry: () => ref.invalidate(ticketsProvider),
              ),
            ],
          ),
          data: (snap) => ListView(
            padding: const EdgeInsets.all(NafarSpacing.lg),
            children: <Widget>[
              if (snap.fromCache)
                Container(
                  margin: const EdgeInsets.only(bottom: NafarSpacing.md),
                  padding: const EdgeInsets.all(NafarSpacing.md),
                  decoration: BoxDecoration(
                    color: NafarColors.warningBg,
                    borderRadius: BorderRadius.circular(NafarRadius.sm),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.wifi_off, color: NafarColors.warning),
                      const SizedBox(width: NafarSpacing.sm),
                      Expanded(
                        child: Text(
                          l10n.ticketsOfflineBanner(
                            Fmt.shortDateTime(context, snap.savedAt),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (snap.tickets.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(NafarSpacing.xxl),
                  child: Text(l10n.ticketsEmpty, textAlign: TextAlign.center),
                ),
              for (final t in snap.tickets)
                Card(
                  elevation: 0,
                  color: NafarColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(NafarRadius.md),
                    side: const BorderSide(color: NafarColors.border),
                  ),
                  child: ListTile(
                    leading: const Icon(
                      Icons.qr_code_2,
                      color: NafarColors.primary,
                      size: 36,
                    ),
                    title: Text(titles[t.eventId] ?? l10n.eventFallbackTitle),
                    subtitle: Text(l10n.ticketSeat(t.seatIndex)),
                    trailing: StatusPill(
                      label: t.status.label(context),
                      tone: t.status.tone,
                    ),
                    onTap: () => context.push(Routes.ticket(t.id)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
