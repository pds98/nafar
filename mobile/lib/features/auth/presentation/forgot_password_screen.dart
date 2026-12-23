import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../application/auth_controller.dart';
import '../data/auth_repository.dart';
import '../domain/phone.dart';
import 'captcha_sheet.dart';

/// "Mot de passe oublié ?": 1) e-mail or phone, 2) the code received (or given
/// by the NAFAR team) and the new password. Signs in at the end.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key, this.identifier = ''});

  /// What was already typed on the sign-in screen.
  final String identifier;

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _identifierForm = GlobalKey<FormState>();
  final _resetForm = GlobalKey<FormState>();
  late final _identifier = TextEditingController(text: widget.identifier);
  final _code = TextEditingController();
  final _password = TextEditingController();

  bool _codeStep = false;
  PasswordResetRequest? _sent; // null when the person already had a code
  bool _busy = false;
  bool _obscure = true;

  @override
  void dispose() {
    _identifier.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!(_identifierForm.currentState?.validate() ?? true)) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(authRepositoryProvider);
      String? captchaToken;
      if ((await repo.publicConfig()).captchaRequired) {
        if (!mounted) return;
        captchaToken = await ref.read(captchaSolverProvider)(
          context,
          ref.read(localeControllerProvider).languageCode,
        );
        if (captchaToken == null || !mounted) return; // closed by the person
      }
      final sent = await repo.forgotPassword(
        _identifier.text.trim(),
        captchaToken: captchaToken,
      );
      if (!mounted) return;
      final again = _codeStep;
      setState(() {
        _sent = sent;
        _codeStep = true;
      });
      if (again && sent.deliveryAvailable) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.codeResent)));
      }
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _haveCode() {
    if (!(_identifierForm.currentState?.validate() ?? false)) return;
    setState(() {
      _sent = null;
      _codeStep = true;
    });
  }

  Future<void> _reset() async {
    if (!(_resetForm.currentState?.validate() ?? false)) return;
    final messenger = ScaffoldMessenger.of(context);
    final done = context.l10n.resetDone;
    setState(() => _busy = true);
    try {
      await ref.read(authControllerProvider.notifier).resetPassword(
            identifier: _identifier.text.trim(),
            code: _code.text.trim(),
            newPassword: _password.text,
          );
      TextInput.finishAutofillContext(); // lets the phone save the new password
      messenger.showSnackBar(SnackBar(content: Text(done)));
      // The router redirect takes over.
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() {
    if (_codeStep) {
      setState(() {
        _codeStep = false;
        _code.clear();
      });
    } else {
      context.go(Routes.passwordLogin);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(context.l10n.resetTitle),
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(NafarSpacing.xl),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: _codeStep ? _buildReset() : _buildIdentifier(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIdentifier() {
    final l10n = context.l10n;
    return Form(
      key: _identifierForm,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(l10n.resetIntro),
          const SizedBox(height: NafarSpacing.lg),
          TextFormField(
            key: const Key('reset-identifier'),
            controller: _identifier,
            keyboardType: TextInputType.emailAddress,
            // Phone numbers and e-mails are always laid out LTR, even in Arabic.
            textDirection: TextDirection.ltr,
            autofillHints: const <String>[
              AutofillHints.username,
              AutofillHints.email,
              AutofillHints.telephoneNumber,
            ],
            onFieldSubmitted: (_) => _send(),
            decoration: InputDecoration(
              labelText: l10n.identifierLabel,
              hintText: l10n.identifierHint,
            ),
            validator: (v) =>
                (v ?? '').trim().length < 3 ? l10n.fieldRequired : null,
          ),
          const SizedBox(height: NafarSpacing.xl),
          FilledButton(
            key: const Key('reset-send'),
            onPressed: _busy ? null : _send,
            child: _busy ? const _Spinner() : Text(l10n.resetSend),
          ),
          const SizedBox(height: NafarSpacing.md),
          TextButton(
            key: const Key('reset-have-code'),
            onPressed: _busy ? null : _haveCode,
            child: Text(l10n.resetHaveCode),
          ),
        ],
      ),
    );
  }

  Widget _buildReset() {
    final l10n = context.l10n;
    final sent = _sent;
    // Isolated so that "+221…" keeps its order inside an Arabic sentence.
    final contact = '\u2066${_identifier.text.trim()}\u2069';
    return Form(
      key: _resetForm,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (sent != null) ...<Widget>[
              Text(
                !sent.deliveryAvailable
                    ? l10n.resetAskTeam
                    : sent.byEmail
                        ? l10n.resetSentEmail(contact)
                        : l10n.resetSentSms(contact),
                key: const Key('reset-info'),
              ),
              if (sent.simulatedCode != null)
                Text(
                  l10n.otpSimulatedCode(sent.simulatedCode!),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: NafarColors.simulated),
                ),
              const SizedBox(height: NafarSpacing.lg),
            ],
            TextFormField(
              key: const Key('reset-code'),
              controller: _code,
              keyboardType: TextInputType.number,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.center,
              autofillHints: const <String>[AutofillHints.oneTimeCode],
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(letterSpacing: 8),
              decoration: InputDecoration(labelText: l10n.otpCodeLabel),
              validator: (v) =>
                  isValidOtpCode((v ?? '').trim()) ? null : l10n.otpCodeInvalid,
            ),
            const SizedBox(height: NafarSpacing.md),
            TextFormField(
              key: const Key('reset-password'),
              controller: _password,
              obscureText: _obscure,
              autofillHints: const <String>[AutofillHints.newPassword],
              onFieldSubmitted: (_) => _reset(),
              decoration: InputDecoration(
                labelText: l10n.resetNewPassword,
                helperText: l10n.passwordTooShort,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (v) =>
                  (v ?? '').length < 8 ? l10n.passwordTooShort : null,
            ),
            const SizedBox(height: NafarSpacing.xl),
            FilledButton(
              key: const Key('reset-submit'),
              onPressed: _busy ? null : _reset,
              child: _busy ? const _Spinner() : Text(l10n.resetSubmit),
            ),
            if (sent != null && sent.deliveryAvailable) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              TextButton(
                key: const Key('reset-resend'),
                onPressed: _busy ? null : _send,
                child: Text(l10n.resendCode),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
}
