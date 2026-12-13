import 'package:flutter/widgets.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/event.dart';
import '../../../core/widgets/status_pill.dart';

extension EventStatusL10n on EventStatus {
  String label(BuildContext context) {
    final l = context.l10n;
    return switch (this) {
      EventStatus.draft => l.eventStatusDraft,
      EventStatus.registrationOpen => l.eventStatusRegistrationOpen,
      EventStatus.registrationClosed => l.eventStatusRegistrationClosed,
      EventStatus.allocated => l.eventStatusAllocated,
      EventStatus.postponed => l.eventStatusPostponed,
      EventStatus.cancelled => l.eventStatusCancelled,
      EventStatus.completed => l.eventStatusCompleted,
      EventStatus.unknown => l.eventStatusUnknown,
    };
  }

  PillTone get tone => switch (this) {
        EventStatus.registrationOpen => PillTone.success,
        EventStatus.allocated => PillTone.info,
        EventStatus.postponed ||
        EventStatus.registrationClosed =>
          PillTone.warning,
        EventStatus.cancelled => PillTone.danger,
        _ => PillTone.neutral,
      };
}
