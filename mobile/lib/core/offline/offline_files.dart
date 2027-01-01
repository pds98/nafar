import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'offline_files_stub.dart'
    if (dart.library.io) 'offline_files_io.dart'
    if (dart.library.js_interop) 'offline_files_web.dart' as impl;

/// Files kept on this phone to read and listen without network: recitations, Quran texts and
/// downloaded videos. Only the person's own copy, inside the app (never shared or exported).
/// Keys are the file's address (a recitation), `api:<path>` (a text) or `clip:<id>` (a video).
abstract class OfflineFiles {
  Future<void> init();

  /// Saved on this phone.
  bool has(String key);

  /// What a player can open right now: a local file, or (in a browser) a prepared copy. Null when
  /// not saved, or not [prepare]d yet in a browser.
  String? playable(String key);

  /// Browser only: makes saved files playable at once (the tap that starts the sound cannot wait).
  Future<void> prepare(Iterable<String> keys);

  /// Downloads [url] and keeps it under [key]. Returns its size in bytes.
  Future<int> saveUrl(String key, String url, {Map<String, String> headers = const <String, String>{}});
  Future<void> saveText(String key, String text);
  Future<String?> readText(String key);
  Future<void> remove(Iterable<String> keys);

  /// Everything whose key starts with [prefix].
  Future<void> removeAll(String prefix);

  /// Bytes used by everything saved.
  int get bytes;
}

/// In memory: tests, and platforms without storage.
class MemoryOfflineFiles implements OfflineFiles {
  final files = <String, int>{};
  final texts = <String, String>{};
  final saved = <String>[];

  @override
  Future<void> init() async {}

  @override
  bool has(String key) => files.containsKey(key) || texts.containsKey(key);

  @override
  String? playable(String key) => files.containsKey(key) ? 'offline://$key' : null;

  @override
  Future<void> prepare(Iterable<String> keys) async {}

  @override
  Future<int> saveUrl(String key, String url, {Map<String, String> headers = const <String, String>{}}) async {
    saved.add(url);
    files[key] = 1000;
    return 1000;
  }

  @override
  Future<void> saveText(String key, String text) async => texts[key] = text;

  @override
  Future<String?> readText(String key) async => texts[key];

  @override
  Future<void> remove(Iterable<String> keys) async {
    for (final k in keys) {
      files.remove(k);
      texts.remove(k);
    }
  }

  @override
  Future<void> removeAll(String prefix) =>
      remove(<String>{...files.keys, ...texts.keys}.where((k) => k.startsWith(prefix)).toList());

  @override
  int get bytes => files.values.fold(0, (a, b) => a + b) + texts.values.fold(0, (a, b) => a + b.length);
}

/// The phone's storage (files on Android/iPhone, the browser's cache in the web app).
OfflineFiles deviceOfflineFiles() => impl.deviceOfflineFiles();

/// Overridden in main() with [deviceOfflineFiles] once opened; in memory otherwise.
final offlineFilesProvider = Provider<OfflineFiles>((ref) => MemoryOfflineFiles());
