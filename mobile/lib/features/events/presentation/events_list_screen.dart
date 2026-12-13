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
import 'event_status_l10n.dart';

class EventsListScreen extends ConsumerWidget {
  const EventsListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(eventsListProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.eventsTitle)),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(eventsListProvider.future),
        child: events.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: <Widget>[
              ErrorView(
                error: e,
                onRetry: () => ref.invalidate(eventsListProvider),
              ),
            ],
          ),
          data: (list) => list.isEmpty
              ? ListView(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(NafarSpacing.xxl),
                      child: Text(
                        context.l10n.eventsEmpty,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(NafarSpacing.lg),
                  itemCount: list.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(height: NafarSpacing.md),
                  itemBuilder: (context, i) => _EventCard(event: list[i]),
                ),
        ),
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({required this.event});

  final NafarEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: NafarColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(NafarRadius.md),
        side: const BorderSide(color: NafarColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(NafarRadius.md),
        onTap: () => context.push(Routes.event(event.id)),
        child: Padding(
          padding: const EdgeInsets.all(NafarSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      event.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: NafarColors.primaryStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: NafarSpacing.sm),
                  StatusPill(
                    label: event.status.label(context),
                    tone: event.status.tone,
                  ),
                ],
              ),
              const SizedBox(height: NafarSpacing.sm),
              Row(
                children: <Widget>[
                  const Icon(
                    Icons.event_outlined,
                    size: 18,
                    color: NafarColors.textMuted,
                  ),
                  const SizedBox(width: NafarSpacing.xs),
                  Expanded(
                    child: Text(
                      Fmt.dateTime(context, event.startsAt),
                      style: const TextStyle(color: NafarColors.textMuted),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
