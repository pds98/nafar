import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/academy.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/models/watch.dart';
import '../../../core/offline/offline_files.dart';
import '../../academy/data/academy_repository.dart';
import '../../mushaf/data/mushaf_repository.dart';
import '../../watch/data/watch_repository.dart';

/// A surah kept on this phone with one reciter: its recitation, and for Hafs its verified text,
/// meaning and book pages.
class SurahDownload {
  const SurahDownload({
    required this.surah,
    required this.name,
    required this.nameAr,
    required this.riwaya,
    required this.reciterId,
    required this.reciterName,
    required this.files,
    required this.bytes,
  });

  factory SurahDownload.fromJson(Map<String, dynamic> j) => SurahDownload(
        surah: j['surah'] as int,
        name: j['name'] as String? ?? '',
        nameAr: j['name_ar'] as String? ?? '',
        riwaya: j['riwaya'] as String? ?? 'hafs',
        reciterId: j['reciter_id'] as String,
        reciterName: j['reciter_name'] as String? ?? '',
        files: <String>[for (final f in j['files'] as List<dynamic>) f as String],
        bytes: j['bytes'] as int? ?? 0,
      );

  final int surah;
  final String name;
  final String nameAr;
  final String riwaya;
  final String reciterId;
  final String reciterName;
  final List<String> files;
  final int bytes;

  String get id => idOf(surah, reciterId);
  static String idOf(int surah, String reciterId) => '$surah/$reciterId';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'surah': surah,
        'name': name,
        'name_ar': nameAr,
        'riwaya': riwaya,
        'reciter_id': reciterId,
        'reciter_name': reciterName,
        'files': files,
        'bytes': bytes,
      };
}

/// A video kept on this phone, to watch without network (in the app only).
class ClipDownload {
  const ClipDownload({required this.id, required this.title, required this.author, required this.audioOnly,
      required this.bytes});

  factory ClipDownload.fromJson(Map<String, dynamic> j) => ClipDownload(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        author: j['author'] as String? ?? '',
        audioOnly: j['audio_only'] == true,
        bytes: j['bytes'] as int? ?? 0,
      );

  final String id;
  final String title;
  final String author;
  final bool audioOnly;
  final int bytes;

  String get key => keyOf(id);
  static String keyOf(String clipId) => 'clip:$clipId';

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'id': id, 'title': title, 'author': author, 'audio_only': audioOnly, 'bytes': bytes};
}

class DownloadsState {
  const DownloadsState({
    this.surahs = const <String, SurahDownload>{},
    this.clips = const <String, ClipDownload>{},
    this.running = const <String, double>{},
    this.failed = const <String>{},
  });

  final Map<String, SurahDownload> surahs;
  final Map<String, ClipDownload> clips;

  /// In progress: id ('1/alafasy' or 'clip:<id>') → 0..1.
  final Map<String, double> running;
  final Set<String> failed;

  int get bytes => surahs.values.fold(0, (a, b) => a + b.bytes) + clips.values.fold(0, (a, b) => a + b.bytes);

  SurahDownload? surah(int surah, String reciterId) => surahs[SurahDownload.idOf(surah, reciterId)];

  DownloadsState copyWith({
    Map<String, SurahDownload>? surahs,
    Map<String, ClipDownload>? clips,
    Map<String, double>? running,
    Set<String>? failed,
  }) =>
      DownloadsState(
        surahs: surahs ?? this.surahs,
        clips: clips ?? this.clips,
        running: running ?? this.running,
        failed: failed ?? this.failed,
      );
}

/// Saves surahs and videos for listening and watching without network.
class DownloadsController extends StateNotifier<DownloadsState> {
  DownloadsController(this._files, this._mushaf, this._watch, this._academy) : super(const DownloadsState()) {
    unawaited(_load());
  }

  final OfflineFiles _files;
  final MushafRepository _mushaf;
  final WatchRepository _watch;
  final AcademyRepository _academy;

  static const _manifest = 'manifest:downloads';

  /// Several files at once, not too many on a weak network.
  static const parallel = 4;

  Future<void> _load() async {
    final raw = await _files.readText(_manifest).catchError((Object _) => null);
    if (raw == null || !mounted) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      state = state.copyWith(
        surahs: <String, SurahDownload>{
          for (final s in (j['surahs'] as List<dynamic>? ?? const <dynamic>[]))
            SurahDownload.fromJson(s as Map<String, dynamic>).id: SurahDownload.fromJson(s),
        },
        clips: <String, ClipDownload>{
          for (final c in (j['clips'] as List<dynamic>? ?? const <dynamic>[]))
            (c as Map<String, dynamic>)['id'] as String: ClipDownload.fromJson(c),
        },
      );
    } on Object {
      // a broken list: downloads can be made again
    }
  }

  Future<void> _save() => _files.saveText(
      _manifest,
      jsonEncode(<String, dynamic>{
        'surahs': <dynamic>[for (final s in state.surahs.values) s.toJson()],
        'clips': <dynamic>[for (final c in state.clips.values) c.toJson()],
      }));

  void _progress(String id, double? v, {bool failed = false}) {
    if (!mounted) return;
    final running = Map<String, double>.of(state.running);
    if (v == null) {
      running.remove(id);
    } else {
      running[id] = v;
    }
    final f = Set<String>.of(state.failed);
    if (failed) {
      f.add(id);
    } else {
      f.remove(id);
    }
    state = state.copyWith(running: running, failed: f);
  }

  /// Saves [s] with [reciter] (all its verses, the basmala too), and for Hafs its text with the
  /// meaning in [lang] and its book pages.
  Future<bool> downloadSurah(Surah s, Reciter reciter, {String lang = 'fr', MushafIndex? index}) async {
    final id = SurahDownload.idOf(s.number, reciter.id);
    if (state.running.containsKey(id)) return false;
    _progress(id, 0);
    try {
      final urls = RecitationPlaylist.of(reciter, s.number, s.ayahs).urls;
      var done = 0;
      var bytes = 0;
      final todo = List<String>.of(urls);
      Future<void> worker() async {
        while (todo.isNotEmpty) {
          final u = todo.removeAt(0);
          if (!_files.has(u)) {
            final n = await _files.saveUrl(u, u);
            bytes += n;
          }
          done++;
          _progress(id, done / urls.length * 0.9);
        }
      }

      await Future.wait(<Future<void>>[for (var i = 0; i < parallel; i++) worker()]);
      // The texts: kept by the app when they are read (see OfflineTextInterceptor).
      await _academy.surahs(reciter.riwaya);
      if (reciter.riwaya == 'hafs') {
        await _watch.verses(surah: s.number, first: 1, last: s.ayahs, riwaya: 'hafs', lang: lang);
        await _mushaf.reciters('hafs');
        if (index != null) {
          final first = index.pageOf((surah: s.number, verse: 1));
          final last = index.pageOf((surah: s.number, verse: s.ayahs));
          for (var p = first; p <= last; p++) {
            await _mushaf.page(p);
          }
        }
      } else {
        await _mushaf.reciters(reciter.riwaya);
      }
      if (!mounted) return false;
      final d = SurahDownload(
        surah: s.number,
        name: s.nameTranslit,
        nameAr: s.nameAr,
        riwaya: reciter.riwaya,
        reciterId: reciter.id,
        reciterName: reciter.name,
        files: urls,
        bytes: bytes + (state.surahs[id]?.bytes ?? 0),
      );
      state = state.copyWith(surahs: <String, SurahDownload>{...state.surahs, id: d});
      await _save();
      _progress(id, null);
      return true;
    } on Object {
      _progress(id, null, failed: true);
      return false;
    }
  }

  Future<void> removeSurah(String id) async {
    final d = state.surahs[id];
    if (d == null) return;
    final rest = <String, SurahDownload>{...state.surahs}..remove(id);
    // A file another download also uses (the basmala) stays.
    final used = <String>{for (final o in rest.values) ...o.files};
    await _files.remove(d.files.where((f) => !used.contains(f)));
    state = state.copyWith(surahs: rest);
    await _save();
  }

  /// Makes a downloaded surah playable at once (in a browser, before the tap).
  Future<void> prepareSurah(int surah, String reciterId) async {
    final d = state.surah(surah, reciterId);
    if (d != null) await _files.prepare(d.files);
  }

  Future<bool> downloadClip(WatchClip c) async {
    final url = c.videoUrl;
    final key = ClipDownload.keyOf(c.id);
    if (url == null || state.running.containsKey(key)) return false;
    _progress(key, 0);
    try {
      final bytes = await _files.saveUrl(key, url);
      if (!mounted) return false;
      final d = ClipDownload(id: c.id, title: c.title, author: c.authorName, audioOnly: c.audioOnly, bytes: bytes);
      state = state.copyWith(clips: <String, ClipDownload>{...state.clips, c.id: d});
      await _save();
      _progress(key, null);
      return true;
    } on Object {
      _progress(key, null, failed: true);
      return false;
    }
  }

  Future<void> removeClip(String id) async {
    await _files.remove(<String>[ClipDownload.keyOf(id)]);
    state = state.copyWith(clips: <String, ClipDownload>{...state.clips}..remove(id));
    await _save();
  }

  /// A downloaded video's playable address (prepared first in a browser).
  Future<String?> clipUrl(String id) async {
    final key = ClipDownload.keyOf(id);
    await _files.prepare(<String>[key]);
    return _files.playable(key);
  }
}

final downloadsProvider = StateNotifierProvider<DownloadsController, DownloadsState>((ref) => DownloadsController(
      ref.watch(offlineFilesProvider),
      ref.watch(mushafRepositoryProvider),
      ref.watch(watchRepositoryProvider),
      ref.watch(academyRepositoryProvider),
    ));

/// Makes a downloaded surah ready to play at once (needed in a browser, nothing on a phone).
final surahPreparedProvider = FutureProvider.autoDispose.family<void, ({int surah, String reciterId})>((ref, k) {
  ref.watch(downloadsProvider.select((s) => s.surah(k.surah, k.reciterId)));
  return ref.read(downloadsProvider.notifier).prepareSurah(k.surah, k.reciterId);
});
