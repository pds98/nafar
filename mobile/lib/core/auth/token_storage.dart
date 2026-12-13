import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Thin wrapper around [FlutterSecureStorage] (Keychain / Android Keystore).
///
/// Holds the access token and the offline ticket cache (QR payloads are
/// bearer credentials, so they are kept in secure storage too).
class SecureStore {
  SecureStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  static const _tokenKey = 'nafar.access_token';
  static const ticketsCacheKey = 'nafar.tickets_cache.v1';
  static const ticketsOwnerKey = 'nafar.tickets_cache.owner';
  static const localeKey = 'nafar.locale';

  String? _memoToken;
  bool _memoLoaded = false;

  Future<String?> readToken() async {
    if (_memoLoaded) return _memoToken;
    _memoToken = await _storage.read(key: _tokenKey);
    _memoLoaded = true;
    return _memoToken;
  }

  /// The account (JWT `sub`) a token belongs to, or null if unreadable.
  /// Not a security check (the server verifies tokens); only used to keep
  /// one account's offline tickets away from another account on this device.
  static String? subjectOf(String? token) {
    if (token == null) return null;
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final json = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final sub = (jsonDecode(json) as Map<String, dynamic>)['sub'];
      return sub is String ? sub : null;
    } on Object {
      return null;
    }
  }

  Future<String?> currentSubject() async => subjectOf(await readToken());

  /// Store the token of a new session. If it belongs to a different account
  /// than the cached offline tickets, those tickets are erased first.
  Future<void> storeSession(String token) async {
    final previous = await read(ticketsOwnerKey);
    if (previous != null && previous != subjectOf(token)) {
      await delete(ticketsCacheKey);
      await delete(ticketsOwnerKey);
    }
    await writeToken(token);
  }

  Future<void> writeToken(String token) async {
    _memoToken = token;
    _memoLoaded = true;
    await _storage.write(key: _tokenKey, value: token);
  }

  Future<void> deleteToken() async {
    _memoToken = null;
    _memoLoaded = true;
    await _storage.delete(key: _tokenKey);
  }

  Future<String?> read(String key) => _storage.read(key: key);

  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  Future<void> delete(String key) => _storage.delete(key: key);
}

final secureStoreProvider = Provider<SecureStore>((ref) => SecureStore());
