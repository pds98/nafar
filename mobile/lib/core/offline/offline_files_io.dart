import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'offline_files.dart';

OfflineFiles deviceOfflineFiles() => IoOfflineFiles();

/// Files in the app's own folder (not visible to other apps), with a small index.
class IoOfflineFiles implements OfflineFiles {
  late Directory _dir;
  final _index = <String, ({String file, int size})>{};
  final _http = Dio();

  File get _indexFile => File('${_dir.path}/index.json');

  static String _name(String key) {
    // FNV-1a 64-bit: a short, stable file name for any key.
    var h = 0xcbf29ce484222325;
    for (final c in utf8.encode(key)) {
      h ^= c;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return '${h.toUnsigned(64).toRadixString(16)}-${key.length}';
  }

  @override
  Future<void> init() async {
    _dir = Directory('${(await getApplicationSupportDirectory()).path}/offline');
    await _dir.create(recursive: true);
    if (await _indexFile.exists()) {
      try {
        final m = jsonDecode(await _indexFile.readAsString()) as Map<String, dynamic>;
        for (final e in m.entries) {
          final v = e.value as Map<String, dynamic>;
          final file = v['file'] as String;
          if (File('${_dir.path}/$file').existsSync()) _index[e.key] = (file: file, size: v['size'] as int);
        }
      } on Object {
        // a broken index: the files are found again when saved again
      }
    }
  }

  Future<void> _writeIndex() => _indexFile.writeAsString(jsonEncode(<String, dynamic>{
        for (final e in _index.entries) e.key: <String, dynamic>{'file': e.value.file, 'size': e.value.size},
      }));

  @override
  bool has(String key) => _index.containsKey(key);

  @override
  String? playable(String key) {
    final e = _index[key];
    return e == null ? null : Uri.file('${_dir.path}/${e.file}').toString();
  }

  @override
  Future<void> prepare(Iterable<String> keys) async {}

  @override
  Future<int> saveUrl(String key, String url, {Map<String, String> headers = const <String, String>{}}) async {
    final name = _name(key);
    final part = '${_dir.path}/$name.part';
    await _http.download(url, part, options: Options(headers: headers));
    final f = await File(part).rename('${_dir.path}/$name');
    final size = await f.length();
    _index[key] = (file: name, size: size);
    await _writeIndex();
    return size;
  }

  @override
  Future<void> saveText(String key, String text) async {
    final name = '${_name(key)}.txt';
    await File('${_dir.path}/$name').writeAsString(text);
    _index[key] = (file: name, size: text.length);
    await _writeIndex();
  }

  @override
  Future<String?> readText(String key) async {
    final e = _index[key];
    if (e == null) return null;
    final f = File('${_dir.path}/${e.file}');
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> remove(Iterable<String> keys) async {
    for (final k in keys) {
      final e = _index.remove(k);
      if (e == null) continue;
      final f = File('${_dir.path}/${e.file}');
      if (await f.exists()) await f.delete();
    }
    await _writeIndex();
  }

  @override
  Future<void> removeAll(String prefix) => remove(_index.keys.where((k) => k.startsWith(prefix)).toList());

  @override
  int get bytes => _index.values.fold(0, (a, b) => a + b.size);
}
