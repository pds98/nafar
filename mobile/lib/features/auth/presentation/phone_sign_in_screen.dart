import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/simulated_badge.dart';
import '../../mushaf/presentation/quran_book_screen.dart';
import '../application/auth_controller.dart';
import '../data/auth_repository.dart';
import '../domain/countries.dart';
import '../domain/phone.dart';
import 'captcha_sheet.dart';

enum _Step { phone, code }

/// Primary sign-in, designed for people without e-mail:
///
/// 1. phone number: Senegal `+221` by default, any country from the picker,
///    or any calling code typed by hand;
/// 2. six-digit SMS code, with a resend countdown. A phone with no account
///    yet gets `full_name_required`: we then ask for a name and a language
///    and resubmit the SAME code (the backend does not consume it).
///
/// E-mail/password stays available under "Autres options".
class PhoneSignInScreen extends ConsumerStatefulWidget {
  const PhoneSignInScreen({
    super.key,
    this.resendDelay = const Duration(seconds: 60),
  });

  /// Delay before "Renvoyer le code" is enabled.
  final Duration resendDelay;

  @override
  ConsumerState<PhoneSignInScreen> createState() => _PhoneSignInScreenState();
}

class _PhoneSignInScreenState extends ConsumerState<PhoneSignInScreen> {
  final _phoneFormKey = GlobalKey<FormState>();
  final _countryCode = TextEditingController(text: defaultCountryCode);
  final _number = TextEditingController();
  final _code = TextEditingController();
  final _fullName = TextEditingController();

  _Step _step = _Step.phone;
  Country? _pickedCountry;
  String? _phone; // E.164, set once a code was requested
  OtpChallenge? _challenge;
  bool _needsName = false;
  String? _language;
  String? _codeError;
  String? _nameError;
  bool _busy = false;
  int _resendLeft = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _countryCode.dispose();
    _number.dispose();
    _code.dispose();
    _fullName.dispose();
    super.dispose();
  }

  void _startCountdown() {
    _timer?.cancel();
    _resendLeft = widget.resendDelay.inSeconds;
    if (_resendLeft <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        _resendLeft -= 1;
        if (_resendLeft <= 0) {
          _resendLeft = 0;
          t.cancel();
        }
      });
    });
  }

  Future<void> _requestCode({bool resend = false}) async {
    final String phone;
    if (resend) {
      if (_phone == null) return;
      phone = _phone!;
    } else {
      if (!(_phoneFormKey.currentState?.validate() ?? false)) return;
      final normalized = normalizePhone(_countryCode.text, _number.text);
      if (normalized == null) return; // validator already reported it
      phone = normalized;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(authRepositoryProvider);
      final language = ref.read(localeControllerProvider).languageCode;
      // Each SMS costs money: when the server asks for it, a bot check comes
      // first (a fresh token every time, resends included).
      String? captchaToken;
      if ((await repo.publicConfig()).captchaRequired) {
        if (!mounted) return;
        captchaToken = await ref.read(captchaSolverProvider)(context, language);
        if (captchaToken == null || !mounted) return; // closed by the user
      }
      final challenge = await repo.requestOtp(
        phone,
        language: language,
        captchaToken: captchaToken,
      );
      if (!mounted) return;
      setState(() {
        _phone = phone;
        _challenge = challenge;
        _step = _Step.code;
        _codeError = null;
        if (!resend) {
          _code.clear();
          _needsName = false;
        }
      });
      _startCountdown();
      if (resend) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.codeResent)));
      }
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final l10n = context.l10n;
    final code = _code.text.trim();
    final name = _fullName.text.trim();
    final codeOk = isValidOtpCode(code);
    final nameOk = !_needsName || name.length >= 2;
    setState(() {
      _codeError = codeOk ? null : l10n.otpCodeInvalid;
      _nameError = nameOk ? null : l10n.fieldRequired;
    });
    if (!codeOk || !nameOk || _phone == null) return;

    final language =
        _language ?? ref.read(localeControllerProvider).languageCode;
    final localeController = ref.read(localeControllerProvider.notifier);
    final createsAccount = _needsName;
    setState(() => _busy = true);
    try {
      await ref.read(authControllerProvider.notifier).verifyOtp(
            OtpVerifyRequest(
              phone: _phone!,
              code: code,
              fullName: createsAccount ? name : null,
              preferredLanguage: language,
            ),
          );
      // A new account starts in the language the person just chose.
      if (createsAccount) {
        unawaited(localeController.setLocale(Locale(language)));
      }
      // The router redirect takes over on success.
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == ApiException.fullNameRequiredCode) {
        setState(() => _needsName = true);
      } else {
        showErrorSnack(context, e);
      }
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _backToPhone() {
    _timer?.cancel();
    setState(() {
      _step = _Step.phone;
      _needsName = false;
      _codeError = null;
      _nameError = null;
      _resendLeft = 0;
    });
  }

  String _selectedCountryFlag() {
    final cc = normalizeCountryCode(_countryCode.text);
    if (cc == null) return '🌐';
    if (cc == '1') {
      // Canada and the United States share +1: keep the one the person chose.
      return (_pickedCountry?.dialCode == '+1'
              ? _pickedCountry!
              : countryForDialCode('+1')!)
          .flag;
    }
    return countryForDialCode('+$cc')?.flag ?? '🌐';
  }

  Future<void> _pickCountry() async {
    final l10n = context.l10n;
    final picked = await showModalBottomSheet<Country>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          builder: (context, controller) => Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(NafarSpacing.md),
                child: Text(
                  l10n.chooseCountry,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Expanded(
                child: ListView.builder(
                  controller: controller,
                  itemCount: phoneCountries.length,
                  itemBuilder: (context, i) {
                    final c = phoneCountries[i];
                    return ListTile(
                      key: Key('country-${c.iso}'),
                      leading: Text(
                        c.flag,
                        style: const TextStyle(fontSize: 24),
                      ),
                      title: Text(c.name),
                      trailing: Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(c.dialCode),
                      ),
                      onTap: () => Navigator.of(context).pop(c),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(NafarSpacing.md),
                child: Text(
                  l10n.otherCountryCodeHint,
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _pickedCountry = picked;
        _countryCode.text = picked.dialCode;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isCode = _step == _Step.code;
    return PopScope(
      canPop: !isCode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isCode) _backToPhone();
      },
      child: Scaffold(
        appBar: isCode
            ? AppBar(
                leading: BackButton(onPressed: _backToPhone),
                title: Text(l10n.otpTitle),
              )
            : null,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(NafarSpacing.xl),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: isCode ? _buildCodeStep(context) : _buildPhoneStep(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhoneStep() {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Form(
      key: _phoneFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            l10n.appTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.displaySmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
              letterSpacing: 4,
            ),
          ),
          const SizedBox(height: NafarSpacing.sm),
          Text(
            l10n.freeNoAds,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: NafarSpacing.xl),
          OutlinedButton.icon(
            key: const Key('guest-reader'),
            icon: const Icon(Icons.menu_book_outlined),
            label: Text(l10n.mushafOpen),
            onPressed: _busy ? null : () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const QuranBookScreen()),
            ),
          ),
          const SizedBox(height: NafarSpacing.xl),
          Text(l10n.phoneSignInTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: NafarSpacing.sm),
          Text(
            l10n.phoneSignInIntro,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: NafarSpacing.lg),
          // Phone numbers are always laid out LTR, even in Arabic.
          Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 132,
                  child: TextFormField(
                    key: const Key('phone-country-code'),
                    controller: _countryCode,
                    onChanged: (_) => setState(() {}),
                    keyboardType: TextInputType.phone,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9+]')),
                      LengthLimitingTextInputFormatter(5),
                    ],
                    decoration: InputDecoration(
                      labelText: l10n.countryCodeLabel,
                      prefixIcon: InkWell(
                        key: const Key('phone-country-picker'),
                        onTap: _pickCountry,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(start: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                _selectedCountryFlag(),
                                style: const TextStyle(fontSize: 20),
                              ),
                              const Icon(Icons.arrow_drop_down, size: 18),
                            ],
                          ),
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 0,
                        minHeight: 0,
                      ),
                    ),
                    validator: (v) => normalizeCountryCode(v ?? '') == null
                        ? l10n.invalidPhone
                        : null,
                  ),
                ),
                const SizedBox(width: NafarSpacing.sm),
                Expanded(
                  child: TextFormField(
                    key: const Key('phone-number'),
                    controller: _number,
                    keyboardType: TextInputType.phone,
                    autofillHints: const <String>[
                      AutofillHints.telephoneNumber,
                    ],
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(
                        RegExp(r'[0-9+ \-.()]'),
                      ),
                    ],
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _requestCode(),
                    decoration: InputDecoration(
                      labelText: l10n.phoneLabel,
                      hintText: l10n.phoneNumberHint,
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return l10n.fieldRequired;
                      }
                      return normalizePhone(_countryCode.text, v) == null
                          ? l10n.invalidPhone
                          : null;
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: NafarSpacing.xl),
          FilledButton.icon(
            key: const Key('phone-submit'),
            onPressed: _busy ? null : _requestCode,
            icon: _busy ? const _Spinner() : const Icon(Icons.sms_outlined),
            label: Text(l10n.sendCodeButton),
          ),
          const SizedBox(height: NafarSpacing.xl),
          Row(
            children: <Widget>[
              const Expanded(child: Divider()),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: NafarSpacing.md,
                ),
                child: Text(
                  l10n.otherOptions,
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
              const Expanded(child: Divider()),
            ],
          ),
          const SizedBox(height: NafarSpacing.sm),
          OutlinedButton.icon(
            key: const Key('other-options'),
            onPressed: () => context.go(Routes.passwordLogin),
            icon: const Icon(Icons.alternate_email),
            label: Text(l10n.passwordLoginLink),
          ),
        ],
      ),
    );
  }

  Widget _buildCodeStep(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final challenge = _challenge;
    final language =
        _language ?? ref.watch(localeControllerProvider).languageCode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          l10n.otpSentTo(formatPhoneForDisplay(_phone ?? '')),
          style: theme.textTheme.bodyLarge,
        ),
        if (challenge != null && challenge.simulated) ...<Widget>[
          const SizedBox(height: NafarSpacing.md),
          Container(
            padding: const EdgeInsets.all(NafarSpacing.md),
            decoration: BoxDecoration(
              color: NafarColors.simulatedBg,
              borderRadius: BorderRadius.circular(NafarRadius.md),
            ),
            child: Row(
              children: <Widget>[
                const SimulatedBadge(),
                const SizedBox(width: NafarSpacing.sm),
                Expanded(
                  child: challenge.simulatedCode != null
                      ? Text(
                          l10n.otpSimulatedCode(challenge.simulatedCode!),
                          key: const Key('otp-simulated-code'),
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: NafarColors.simulated,
                          ),
                        )
                      : Text(l10n.otpSimulatedInfo),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: NafarSpacing.lg),
        TextField(
          key: const Key('otp-code'),
          controller: _code,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
          autofillHints: const <String>[AutofillHints.oneTimeCode],
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 8),
          decoration: InputDecoration(
            labelText: l10n.otpCodeLabel,
            errorText: _codeError,
            counterText: '',
          ),
          onChanged: (v) {
            // Sign in as soon as the sixth digit is typed (existing accounts).
            if (v.length == 6 && !_needsName && !_busy) _verify();
          },
          onSubmitted: (_) => _verify(),
        ),
        if (_needsName) ...<Widget>[
          const SizedBox(height: NafarSpacing.xl),
          Text(l10n.newAccountTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: NafarSpacing.sm),
          Text(
            l10n.newAccountIntro,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: NafarSpacing.md),
          TextField(
            key: const Key('otp-full-name'),
            controller: _fullName,
            textCapitalization: TextCapitalization.words,
            autofillHints: const <String>[AutofillHints.name],
            decoration: InputDecoration(
              labelText: l10n.fullNameLabel,
              errorText: _nameError,
            ),
          ),
          const SizedBox(height: NafarSpacing.md),
          Text(l10n.preferredLanguageLabel, style: theme.textTheme.titleSmall),
          const SizedBox(height: NafarSpacing.sm),
          Wrap(
            spacing: NafarSpacing.sm,
            runSpacing: NafarSpacing.sm,
            children: <Widget>[
              for (final l in nafarLocales)
                ChoiceChip(
                  key: Key('otp-language-${l.languageCode}'),
                  label: Text(
                    nafarLocaleNames[l.languageCode] ?? l.languageCode,
                  ),
                  selected: language == l.languageCode,
                  onSelected: (_) => setState(() => _language = l.languageCode),
                ),
            ],
          ),
        ],
        const SizedBox(height: NafarSpacing.xl),
        FilledButton(
          key: const Key('otp-submit'),
          onPressed: _busy ? null : _verify,
          child: _busy
              ? const _Spinner()
              : Text(_needsName ? l10n.createAccountButton : l10n.verifyButton),
        ),
        const SizedBox(height: NafarSpacing.md),
        TextButton(
          key: const Key('otp-resend'),
          onPressed: (_busy || _resendLeft > 0)
              ? null
              : () => _requestCode(resend: true),
          child: Text(
            _resendLeft > 0 ? l10n.resendCodeIn(_resendLeft) : l10n.resendCode,
          ),
        ),
        TextButton(
          onPressed: _busy ? null : _backToPhone,
          child: Text(l10n.changeNumber),
        ),
      ],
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
