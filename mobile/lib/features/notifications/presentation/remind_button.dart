import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../data/notifications_repository.dart';

/// "Remind me" for a recital (10 minutes before) or an event (30 minutes before).
class RemindButton extends ConsumerWidget {
  const RemindButton({super.key, required this.kind, required this.id, this.onDark = false});

  /// recital or event.
  final String kind;
  final String id;
  final bool onDark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final on = ref.watch(remindersProvider).contains('$kind:$id');
    final fg = onDark ? const Color(0xFFFAF8F1) : null;
    return OutlinedButton.icon(
      key: Key('remind-$kind'),
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        side: onDark ? const BorderSide(color: Color(0x40EEF2EC), width: 1.5) : null,
      ),
      icon: Icon(on ? Icons.notifications_active : Icons.notifications_none),
      label: Text(on ? l10n.reminderOn : l10n.remindMe),
      onPressed: () async {
        final messenger = ScaffoldMessenger.of(context);
        try {
          await ref.read(remindersProvider.notifier).toggle(kind, id);
          if (!on) {
            messenger.showSnackBar(
                SnackBar(content: Text(kind == 'recital' ? l10n.reminderSetRecital : l10n.reminderSetEvent)));
          }
        } on Object {
          // the button goes back to its state; nothing else to say
        }
      },
    );
  }
}
