import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/routes.dart';
import '../../../core/widgets/error_view.dart';
import '../application/gate_controller.dart';

/// Entrances this staff member controls (kept for offline use).
class GatesScreen extends ConsumerWidget {
  const GatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final gates = ref.watch(myGatesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.gatesTitle)),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(myGatesProvider.future),
        child: gates.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: <Widget>[
              ErrorView(
                  error: e, onRetry: () => ref.invalidate(myGatesProvider)),
            ],
          ),
          data: (list) => list.isEmpty
              ? ListView(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(l10n.gatesEmpty, textAlign: TextAlign.center),
                    ),
                  ],
                )
              : ListView(
                  children: <Widget>[
                    for (final g in list)
                      ListTile(
                        leading: const Icon(Icons.door_front_door_outlined),
                        title: Text(g.eventTitle),
                        subtitle: Text(
                          '${g.venueName}, ${g.city}\n'
                          '${Fmt.dateTime(context, g.startsAt)}',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(Routes.gate(g.eventVenueId)),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
