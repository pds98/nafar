import 'package:flutter/material.dart';

import '../api/api_exception.dart';
import '../l10n/l10n.dart';
import '../theme/tokens.dart';

/// User-facing message: backend error `code`s are translated; the English
/// backend `message` is only used as a last resort.
String errorMessage(BuildContext context, Object error) {
  final l10n = context.l10n;
  final e = ApiException.from(error);
  if (e.isNetworkError) return l10n.errorNetwork;
  if (e.isRateLimited) return l10n.errorRateLimited;
  final byCode = switch (e.code) {
    'invalid_credentials' => l10n.errorInvalidCredentials,
    'account_exists' => l10n.errorAccountExists,
    'registration_not_open' => l10n.registrationNotOpen,
    'already_applied' => l10n.errorAlreadyApplied,
    'party_too_large' => l10n.errorPartyTooLarge,
    'venue_not_approved' => l10n.errorVenueNotApproved,
    'unknown_category' => l10n.errorGeneric,
    'remote_disabled' => l10n.errorRemoteDisabled,
    'deadline_passed' => l10n.errorDeadlinePassed,
    'registration_window_closed' => l10n.errorWindowClosed,
    'entries_frozen' => l10n.errorEntriesFrozen,
    'not_selected' || 'nothing_to_confirm' => l10n.errorNotSelected,
    'forbidden' => l10n.errorForbidden,
    'guardian_required' => l10n.talentsErrGuardian,
    'adult_applies_alone' => l10n.talentsErrAdult,
    'consent_required' || 'consent_outdated' => l10n.talentsErrConsent,
    'age_out_of_range' => l10n.talentsErrAge,
    'applications_closed' => l10n.talentsErrClosed,
    ApiException.otpInvalidCode => l10n.errorOtpInvalid,
    'captcha_failed' => l10n.errorCaptcha,
    ApiException.invalidTokenCode => l10n.errorSessionExpired,
    'account_disabled' => l10n.errorAccountDisabled,
    'account_needs_staff_review' => l10n.errorStaffReview,
    ApiException.validationErrorCode => l10n.errorValidation,
    _ => null,
  };
  if (byCode != null) return byCode;
  if (e.statusCode != null && e.message.isNotEmpty) return e.message;
  return l10n.errorGeneric;
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(
              Icons.cloud_off_outlined,
              color: NafarColors.textMuted,
              size: 40,
            ),
            const SizedBox(height: NafarSpacing.md),
            Text(errorMessage(context, error), textAlign: TextAlign.center),
            if (onRetry != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.lg),
              OutlinedButton(
                onPressed: onRetry,
                child: Text(context.l10n.retry),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

void showErrorSnack(BuildContext context, Object error) {
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(errorMessage(context, error))));
}
