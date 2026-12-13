import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

// Flutter's Global*Localizations do not ship Wolof. These delegates make the
// framework widgets (date pickers, back-button tooltips, ...) fall back to
// French when the app locale is "wo", while app strings still come from
// app_wo.arb. Text direction stays LTR.

const Locale _fallback = Locale('fr');

bool _isWolof(Locale locale) => locale.languageCode == 'wo';

class WolofMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const WolofMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => _isWolof(locale);

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      GlobalMaterialLocalizations.delegate.load(_fallback);

  @override
  bool shouldReload(WolofMaterialLocalizationsDelegate old) => false;
}

class WolofCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const WolofCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => _isWolof(locale);

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      GlobalCupertinoLocalizations.delegate.load(_fallback);

  @override
  bool shouldReload(WolofCupertinoLocalizationsDelegate old) => false;
}

class WolofWidgetsLocalizationsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const WolofWidgetsLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => _isWolof(locale);

  @override
  Future<WidgetsLocalizations> load(Locale locale) =>
      GlobalWidgetsLocalizations.delegate.load(_fallback);

  @override
  bool shouldReload(WolofWidgetsLocalizationsDelegate old) => false;
}

const List<LocalizationsDelegate<dynamic>> wolofFallbackDelegates =
    <LocalizationsDelegate<dynamic>>[
  WolofMaterialLocalizationsDelegate(),
  WolofCupertinoLocalizationsDelegate(),
  WolofWidgetsLocalizationsDelegate(),
];
