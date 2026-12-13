import 'package:flutter/widgets.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/application.dart';
import '../../../core/widgets/status_pill.dart';

extension ApplicationStatusL10n on ApplicationStatus {
  String label(BuildContext context) {
    final l = context.l10n;
    return switch (this) {
      ApplicationStatus.applied => l.appStatusApplied,
      ApplicationStatus.selected => l.appStatusSelected,
      ApplicationStatus.waitlisted => l.appStatusWaitlisted,
      ApplicationStatus.confirmed => l.appStatusConfirmed,
      ApplicationStatus.declined => l.appStatusDeclined,
      ApplicationStatus.expired => l.appStatusExpired,
      ApplicationStatus.cancelled => l.appStatusCancelled,
      ApplicationStatus.unknown => l.appStatusUnknown,
    };
  }

  PillTone get tone => switch (this) {
        ApplicationStatus.selected => PillTone.warning,
        ApplicationStatus.confirmed => PillTone.success,
        ApplicationStatus.waitlisted ||
        ApplicationStatus.applied =>
          PillTone.info,
        ApplicationStatus.expired ||
        ApplicationStatus.cancelled =>
          PillTone.danger,
        ApplicationStatus.declined ||
        ApplicationStatus.unknown =>
          PillTone.neutral,
      };
}

class ApplicationStatusPill extends StatelessWidget {
  const ApplicationStatusPill({super.key, required this.status});

  final ApplicationStatus status;

  @override
  Widget build(BuildContext context) =>
      StatusPill(label: status.label(context), tone: status.tone);
}
