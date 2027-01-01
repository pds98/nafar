import 'package:flutter/material.dart';

import '../api/api_exception.dart';
import '../l10n/l10n.dart';
import '../theme/tokens.dart';

/// User-facing message, always in the app's language: the backend `message` is for developers and is
/// never shown.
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
    'wrong_password' => l10n.errorWrongPassword,
    'last_admin' => l10n.errorLastAdmin,
    'holder_inside' => l10n.errorInside,
    'adult_only' || 'adult_required' => l10n.errorAdultsOnly,
    'already_cancelled' ||
    'already_registered' ||
    'already_published' ||
    'already_validated' ||
    'already_decided' =>
      l10n.errorAlreadyDone,
    final c? when c.endsWith('_not_found') => l10n.errorNotFound,
    _ => null,
  };
  if (byCode != null) return byCode;
  final status = e.statusCode ?? 0;
  if (status == 404) return l10n.errorNotFound;
  if (status >= 500) return l10n.errorServer;
  if (status >= 400) return l10n.errorNotPossible;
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
