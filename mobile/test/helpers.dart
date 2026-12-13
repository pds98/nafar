import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nafar/core/auth/token_storage.dart';
import 'package:nafar/core/l10n/l10n.dart';
import 'package:nafar/core/l10n/wolof_fallback.dart';
import 'package:nafar/core/theme/app_theme.dart';

/// In-memory replacement for secure storage (no platform channels in tests).
class InMemorySecureStore extends SecureStore {
  InMemorySecureStore([Map<String, String>? seed])
      : _data = <String, String>{...?seed};

  final Map<String, String> _data;
  static const _tokenKey = 'nafar.access_token';

  @override
  Future<String?> readToken() async => _data[_tokenKey];

  @override
  Future<void> writeToken(String token) async {
    _data[_tokenKey] = token;
  }

  @override
  Future<void> deleteToken() async {
    _data.remove(_tokenKey);
  }

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

/// Wraps [child] in ProviderScope + MaterialApp with NAFAR localizations.
Widget testApp(
  Widget child, {
  Locale locale = const Locale('fr'),
  List<Override> overrides = const <Override>[],
  SecureStore? store,
}) {
  return ProviderScope(
    overrides: <Override>[
      secureStoreProvider.overrideWithValue(store ?? InMemorySecureStore()),
      ...overrides,
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        ...AppLocalizations.localizationsDelegates,
        ...wolofFallbackDelegates,
      ],
      home: child,
    ),
  );
}
