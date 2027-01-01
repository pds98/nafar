import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../application/auth_controller.dart';
import '../data/auth_repository.dart';

enum _ContactMethod { phone, email }

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _fullName = TextEditingController();
  final _contact = TextEditingController();
  final _password = TextEditingController();
  _ContactMethod _method = _ContactMethod.phone;
  String? _language;
  bool _busy = false;

  @override
  void dispose() {
    _fullName.dispose();
    _contact.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit(String language) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    final contact = _contact.text.trim();
    try {
      await ref.read(authControllerProvider.notifier).register(
            RegisterRequest(
              fullName: _fullName.text.trim(),
              password: _password.text,
              preferredLanguage: language,
              phone: _method == _ContactMethod.phone ? contact : null,
              email: _method == _ContactMethod.email ? contact : null,
            ),
          );
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final language =
        _language ?? ref.watch(localeControllerProvider).languageCode;
    final isPhone = _method == _ContactMethod.phone;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.registerTitle),
        leading: BackButton(onPressed: () => context.go(Routes.passwordLogin)),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(NafarSpacing.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextFormField(
                      controller: _fullName,
                      textCapitalization: TextCapitalization.words,
                      autofillHints: const <String>[AutofillHints.name],
                      decoration: InputDecoration(
                        labelText: l10n.fullNameLabel,
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? l10n.fieldRequired
                          : null,
                    ),
                    const SizedBox(height: NafarSpacing.lg),
                    SegmentedButton<_ContactMethod>(
                      segments: <ButtonSegment<_ContactMethod>>[
                        ButtonSegment<_ContactMethod>(
                          value: _ContactMethod.phone,
                          icon: const Icon(Icons.phone_outlined),
                          label: Text(l10n.contactMethodPhone),
                        ),
                        ButtonSegment<_ContactMethod>(
                          value: _ContactMethod.email,
                          icon: const Icon(Icons.alternate_email),
                          label: Text(l10n.contactMethodEmail),
                        ),
                      ],
                      selected: <_ContactMethod>{_method},
                      onSelectionChanged: (s) => setState(() {
                        _method = s.first;
                        _contact.clear();
                      }),
                    ),
                    const SizedBox(height: NafarSpacing.md),
                    TextFormField(
                      controller: _contact,
                      keyboardType: isPhone
                          ? TextInputType.phone
                          : TextInputType.emailAddress,
                      autofillHints: <String>[
                        if (isPhone)
                          AutofillHints.telephoneNumber
                        else
                          AutofillHints.email,
                      ],
                      // Phone numbers and e-mails are always laid out LTR, even in Arabic.
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: isPhone ? l10n.phoneLabel : l10n.emailLabel,
                        hintText:
                            isPhone ? '+221 7X XXX XX XX' : 'nom@exemple.sn',
                      ),
                      validator: (v) {
                        final value = v?.trim() ?? '';
                        if (value.isEmpty) return l10n.fieldRequired;
                        if (!isPhone && !value.contains('@'))
                          return l10n.invalidEmail;
                        return null;
                      },
                    ),
                    const SizedBox(height: NafarSpacing.md),
                    TextFormField(
                      controller: _password,
                      obscureText: true,
                      autofillHints: const <String>[AutofillHints.newPassword],
                      decoration: InputDecoration(
                        labelText: l10n.passwordLabel,
                      ),
                      validator: (v) => (v == null || v.length < 8)
                          ? l10n.passwordTooShort
                          : null,
                    ),
                    const SizedBox(height: NafarSpacing.md),
                    DropdownButtonFormField<String>(
                      value: language,
                      decoration: InputDecoration(
                        labelText: l10n.preferredLanguageLabel,
                      ),
                      items: <DropdownMenuItem<String>>[
                        for (final l in nafarLocales)
                          DropdownMenuItem<String>(
                            value: l.languageCode,
                            child: Text(
                              nafarLocaleNames[l.languageCode] ??
                                  l.languageCode,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _language = v),
                    ),
                    const SizedBox(height: NafarSpacing.xl),
                    FilledButton(
                      onPressed: _busy ? null : () => _submit(language),
                      child: _busy
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(l10n.registerButton),
                    ),
                    const SizedBox(height: NafarSpacing.md),
                    TextButton(
                      onPressed: () => context.go(Routes.login),
                      child: Text(l10n.haveAccount),
                    ),
                    TextButton(
                      onPressed: () => context.push(Routes.privacy),
                      child: Text(l10n.privacyRead, textAlign: TextAlign.center),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
