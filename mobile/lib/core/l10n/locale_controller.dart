import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/token_storage.dart';

/// Languages offered in the app. Wolof ("wo") is complete but machine-drafted:
/// it must be reviewed by a native speaker before release (see README).
const List<Locale> nafarLocales = <Locale>[
  Locale('fr'),
  Locale('wo'),
  Locale('en'),
  Locale('ar'),
];

/// Native names, shown in the language picker.
const Map<String, String> nafarLocaleNames = <String, String>{
  'fr': 'Français',
  'wo': 'Wolof',
  'en': 'English',
  'ar': 'العربية',
};

const Set<String> _rtlLanguages = <String>{'ar', 'fa', 'he', 'ur'};

TextDirection textDirectionFor(Locale locale) =>
    _rtlLanguages.contains(locale.languageCode)
        ? TextDirection.rtl
        : TextDirection.ltr;

/// Locale to use with `package:intl` formatters. Wolof has no CLDR date data
/// in intl, so French (the Senegalese administrative language) is used.
String intlLocaleFor(Locale locale) =>
    locale.languageCode == 'wo' ? 'fr' : locale.languageCode;

/// The first language of the phone that the app speaks; French otherwise.
Locale phoneLocale(Iterable<Locale> phone) {
  for (final l in phone) {
    if (nafarLocaleNames.containsKey(l.languageCode)) return Locale(l.languageCode);
  }
  return const Locale('fr');
}

/// Current UI locale: the phone's until one is chosen, then the choice, kept in secure storage.
class LocaleController extends Notifier<Locale> {
  @override
  Locale build() {
    unawaited(_restore());
    return phoneLocale(WidgetsBinding.instance.platformDispatcher.locales);
  }

  Future<void> _restore() async {
    try {
      final saved =
          await ref.read(secureStoreProvider).read(SecureStore.localeKey);
      if (saved != null && nafarLocaleNames.containsKey(saved)) {
        state = Locale(saved);
      }
    } on Exception {
      // Storage unavailable: keep the default locale.
    }
  }

  Future<void> setLocale(Locale locale) async {
    state = locale;
    await ref
        .read(secureStoreProvider)
        .write(SecureStore.localeKey, locale.languageCode);
  }
}

final localeControllerProvider = NotifierProvider<LocaleController, Locale>(
  LocaleController.new,
);
