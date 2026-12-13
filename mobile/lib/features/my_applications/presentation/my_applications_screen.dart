import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/idempotency.dart';
import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/application.dart';
import '../../../core/models/event.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../events/data/events_repository.dart';
import '../../tickets/data/tickets_repository.dart';
import '../data/applications_repository.dart';
import 'application_status_l10n.dart';

class MyApplicationsScreen extends ConsumerWidget {
  const MyApplicationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final apps = ref.watch(myApplicationsProvider);
    // Best-effort lookup of event titles (applications only carry event_id).
    final titles = <String, String>{
      for (final e
          in ref.watch(eventsListProvider).valueOrNull ?? const <NafarEvent>[])
        e.id: e.title,
    };

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.myApplicationsTitle)),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(myApplicationsProvider.future),
        child: apps.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: <Widget>[
              ErrorView(
                error: e,
                onRetry: () => ref.invalidate(myApplicationsProvider),
              ),
            ],
          ),
          data: (list) => list.isEmpty
              ? ListView(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(NafarSpacing.xxl),
                      child: Text(
                        context.l10n.myApplicationsEmpty,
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
                  itemBuilder: (context, i) => ApplicationCard(
                    application: list[i],
                    eventTitle: titles[list[i].eventId] ??
                        context.l10n.eventFallbackTitle,
                  ),
                ),
        ),
      ),
    );
  }
}

class ApplicationCard extends ConsumerStatefulWidget {
  const ApplicationCard({
    super.key,
    required this.application,
    required this.eventTitle,
  });

  final Application application;
  final String eventTitle;

  @override
  ConsumerState<ApplicationCard> createState() => _ApplicationCardState();
}

class _ApplicationCardState extends ConsumerState<ApplicationCard> {
  bool _busy = false;
  Timer? _ticker;

  /// Reused across retries of the same "confirm" intent.
  final String _confirmKey = IdempotencyKeys.generate();

  @override
  void initState() {
    super.initState();
    if (widget.application.status == ApplicationStatus.selected) {
      // Refresh the remaining-time label once a minute.
      _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _confirm() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(applicationsRepositoryProvider)
          .confirm(widget.application.id, idempotencyKey: _confirmKey);
      ref
        ..invalidate(myApplicationsProvider)
        ..invalidate(ticketsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.confirmedSnack)));
      }
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decline() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.declineConfirmTitle),
        content: Text(l10n.declineConfirmBody),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: NafarColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.declineButton),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(applicationsRepositoryProvider)
          .decline(widget.application.id);
      ref.invalidate(myApplicationsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.declinedSnack)));
      }
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final a = widget.application;
    final theme = Theme.of(context);

    return Card(
      elevation: 0,
      color: NafarColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(NafarRadius.md),
        side: BorderSide(
          color: a.status == ApplicationStatus.selected
              ? NafarColors.accent
              : NafarColors.border,
          width: a.status == ApplicationStatus.selected ? 2 : 1,
        ),
      ),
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
                    widget.eventTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                ApplicationStatusPill(status: a.status),
              ],
            ),
            const SizedBox(height: NafarSpacing.xs),
            Text(
              '${a.mode == ParticipationMode.physical ? l10n.modePhysical : l10n.modeRemote}'
              ' · ${l10n.partySizeValue(a.partySize)}',
              style: const TextStyle(color: NafarColors.textMuted),
            ),
            const SizedBox(height: NafarSpacing.md),
            ..._statusBody(context, a),
          ],
        ),
      ),
    );
  }

  List<Widget> _statusBody(BuildContext context, Application a) {
    final l10n = context.l10n;
    switch (a.status) {
      case ApplicationStatus.applied:
        return <Widget>[Text(l10n.appliedInfo)];
      case ApplicationStatus.selected:
        final deadline = a.confirmDeadline;
        return <Widget>[
          if (deadline != null) ...<Widget>[
            Text(
              l10n.confirmBefore(Fmt.dateTime(context, deadline)),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(
              l10n.timeLeft(
                compactDuration(
                  deadline.difference(DateTime.now()),
                  dayUnit: l10n.countdownDays,
                  hourUnit: l10n.countdownHours,
                  minuteUnit: l10n.countdownMinutes,
                ),
              ),
              style: const TextStyle(color: NafarColors.warning),
            ),
            const SizedBox(height: NafarSpacing.md),
          ],
          Wrap(
            spacing: NafarSpacing.sm,
            runSpacing: NafarSpacing.sm,
            children: <Widget>[
              FilledButton(
                onPressed: _busy || !a.canRespond ? null : _confirm,
                child: Text(l10n.confirmButton),
              ),
              OutlinedButton(
                onPressed: _busy || !a.canRespond ? null : _decline,
                child: Text(l10n.declineButton),
              ),
            ],
          ),
        ];
      case ApplicationStatus.waitlisted:
        return <Widget>[
          if (a.waitlistPosition != null)
            Text(l10n.waitlistPosition(a.waitlistPosition!)),
        ];
      case ApplicationStatus.confirmed:
        return <Widget>[Text(l10n.confirmedInfo)];
      case ApplicationStatus.expired:
        return <Widget>[Text(l10n.expiredInfo)];
      case ApplicationStatus.declined:
        return <Widget>[Text(l10n.declinedInfo)];
      case ApplicationStatus.cancelled:
        return <Widget>[Text(l10n.cancelledInfo)];
      case ApplicationStatus.unknown:
        return const <Widget>[];
    }
  }
}
