import 'package:flutter/widgets.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/ticket.dart';
import '../../../core/widgets/status_pill.dart';

extension TicketStatusL10n on TicketStatus {
  String label(BuildContext context) {
    final l = context.l10n;
    return switch (this) {
      TicketStatus.valid => l.ticketStatusValid,
      TicketStatus.revoked => l.ticketStatusRevoked,
      TicketStatus.unknown => l.ticketStatusUnknown,
    };
  }

  PillTone get tone => switch (this) {
        TicketStatus.valid => PillTone.success,
        TicketStatus.revoked => PillTone.danger,
        TicketStatus.unknown => PillTone.neutral,
      };
}
