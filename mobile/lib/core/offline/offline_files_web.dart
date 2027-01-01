import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'offline_files.dart';

OfflineFiles deviceOfflineFiles() => WebOfflineFiles();

/// The browser's Cache Storage (kept for the site, works without network once saved), with the
/// index in localStorage. Sound and video play from a prepared object URL, so that the tap that
/// starts them does not wait.
class WebOfflineFiles implements OfflineFiles {
  static const _cacheName = 'nafar-offline';
  static const _indexKey = 'nafar.offline.index';
  final _index = <String, int>{};
  final _urls = <String, String>{};

  static String _req(String key) => 'https://offline.nafar.invalid/${Uri.encodeComponent(key)}';

  Future<web.Cache> _cache() => web.window.caches.open(_cacheName).toDart;

  @override
  Future<void> init() async {
    final raw = web.window.localStorage.getItem(_indexKey);
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in m.entries) {
        _index[e.key] = e.value as int;
      }
    } on Object {
      // a broken index: start again
    }
  }

  void _writeIndex() => web.window.localStorage.setItem(_indexKey, jsonEncode(_index));

  @override
  bool has(String key) => _index.containsKey(key);

  @override
  String? playable(String key) => _urls[key];

  @override
  Future<void> prepare(Iterable<String> keys) async {
    final todo = keys.where((k) => _index.containsKey(k) && !_urls.containsKey(k)).toList();
    if (todo.isEmpty) return;
    final cache = await _cache();
    for (final k in todo) {
      final res = await cache.match(_req(k).toJS).toDart;
      if (res == null) {
        _index.remove(k);
        continue;
      }
      final blob = await res.blob().toDart;
      _urls[k] = web.URL.createObjectURL(blob);
    }
    _writeIndex();
  }

  @override
  Future<int> saveUrl(String key, String url, {Map<String, String> headers = const <String, String>{}}) async {
    final h = web.Headers();
    headers.forEach((name, value) => h.append(name, value));
    final res = await web.window.fetch(url.toJS, web.RequestInit(headers: h)).toDart;
    if (!res.ok) throw StateError('download failed (${res.status})');
    final blob = await res.blob().toDart;
    final cache = await _cache();
    await cache.put(_req(key).toJS, web.Response(blob)).toDart;
    _index[key] = blob.size;
    _writeIndex();
    return blob.size;
  }

  @override
  Future<void> saveText(String key, String text) async {
    final cache = await _cache();
    await cache.put(_req(key).toJS, web.Response(text.toJS)).toDart;
    _index[key] = text.length;
    _writeIndex();
  }

  @override
  Future<String?> readText(String key) async {
    if (!_index.containsKey(key)) return null;
    final res = await (await _cache()).match(_req(key).toJS).toDart;
    return res == null ? null : (await res.text().toDart).toDart;
  }

  @override
  Future<void> remove(Iterable<String> keys) async {
    final cache = await _cache();
    for (final k in keys) {
      _index.remove(k);
      final u = _urls.remove(k);
      if (u != null) web.URL.revokeObjectURL(u);
      await cache.delete(_req(k).toJS).toDart;
    }
    _writeIndex();
  }

  @override
  Future<void> removeAll(String prefix) => remove(_index.keys.where((k) => k.startsWith(prefix)).toList());

  @override
  int get bytes => _index.values.fold(0, (a, b) => a + b);
}
