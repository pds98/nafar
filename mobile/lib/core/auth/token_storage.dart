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
  static const localeKey = 'nafar.locale';

  String? _memoToken;
  bool _memoLoaded = false;

  Future<String?> readToken() async {
    if (_memoLoaded) return _memoToken;
    _memoToken = await _storage.read(key: _tokenKey);
    _memoLoaded = true;
    return _memoToken;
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
