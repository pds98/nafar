import 'features/learn/application/solo_beads.dart';
import 'features/learn/presentation/parcours.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/auth/token_storage.dart';
import 'core/offline/offline_files.dart';
import 'core/prefs/app_prefs.dart';
import 'features/quran_progress/data/progress_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Android 14 and older: draw behind the system bars, as newer phones and the iPhone do (else a black band).
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  // Load CLDR date symbols for fr / en / ar (Wolof falls back to fr).
  await initializeDateFormatting();
  final prefs = await SharedPreferences.getInstance();
  final sessions = _SessionStore();
  try {
    sessions.owner.value = await sessions.currentSubject();
  } on Exception {
    // No readable identity: do not load a previous account's data.
  }
  // Saved recitations, texts and videos; in memory if the phone's storage cannot be opened.
  OfflineFiles offline = deviceOfflineFiles();
  try {
    await offline.init();
  } on Object {
    offline = MemoryOfflineFiles();
  }
  runApp(ValueListenableBuilder<String?>(
    valueListenable: sessions.owner,
    builder: (context, subject, _) {
      final owner = subject == null || subject.isEmpty ? null : base64Url.encode(utf8.encode(subject));
      // Rebuild all in-memory controllers, navigation stacks and cached API results
      // on account change. Never guess which account owns unscoped legacy data.
      return ProviderScope(
        key: ValueKey<String?>(owner),
        overrides: <Override>[
          secureStoreProvider.overrideWithValue(sessions),
          coachProvider.overrideWith((ref) => owner == null ? Coach() : Coach(prefs, 'nafar.coach.v1.$owner')),
          soloBeadsProvider.overrideWith((ref) => SoloBeadsKeeper(prefs, owner ?? 'guest')),
          prefsStoreProvider.overrideWithValue(SharedPrefsStore(prefs, account: owner ?? 'guest')),
          progressStoreProvider.overrideWithValue(
            owner == null ? MemoryProgressStore() : SharedPrefsProgressStore(prefs, account: owner),
          ),
          offlineFilesProvider.overrideWithValue(
            owner == null ? MemoryOfflineFiles() : AccountFiles(offline, owner),
          ),
        ],
        child: const NafarApp(),
      );
    },
  ));
}

class _SessionStore extends SecureStore {
  final owner = ValueNotifier<String?>(null);

  @override
  Future<void> writeToken(String token) async {
    await super.writeToken(token);
    owner.value = SecureStore.subjectOf(token);
  }

  @override
  Future<void> deleteToken() async {
    try {
      await super.deleteToken();
    } finally {
      owner.value = null;
    }
  }
}

/// Every lookup, including the download manifest, belongs to one profile.
/// The backing store is opened once to avoid two writers racing on its index.
class AccountFiles implements OfflineFiles {
  AccountFiles(this._files, this._owner);
  final OfflineFiles _files;
  final String _owner;
  String _key(String key) => 'profile.v2:$_owner:$key';

  @override
  Future<void> init() async {}
  @override
  bool has(String key) => _files.has(_key(key));
  @override
  String? playable(String key) => _files.playable(_key(key));
  @override
  Future<void> prepare(Iterable<String> keys) => _files.prepare(keys.map(_key));
  @override
  Future<int> saveUrl(String key, String url, {Map<String, String> headers = const <String, String>{}}) =>
      _files.saveUrl(_key(key), url, headers: headers);
  @override
  Future<void> saveText(String key, String text) => _files.saveText(_key(key), text);
  @override
  Future<String?> readText(String key) => _files.readText(_key(key));
  @override
  Future<void> remove(Iterable<String> keys) => _files.remove(keys.map(_key));
  @override
  Future<void> removeAll(String prefix) => _files.removeAll(_key(prefix));
  // Device-wide storage use. Per-profile totals come from DownloadsState.
  @override
  int get bytes => _files.bytes;
}
