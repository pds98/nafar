import 'package:flutter/widgets.dart';

import '../../core/l10n/l10n.dart';
import '../../core/models/json.dart';
import '../../core/models/mushaf.dart';

/// Where each juz begins (Hafs, Madani mushaf), same data as backend/app/data/quran_surahs.json.
const List<VerseRef> juzStarts = <VerseRef>[
  (surah: 1, verse: 1), (surah: 2, verse: 142), (surah: 2, verse: 253), (surah: 3, verse: 93), (surah: 4, verse: 24),
  (surah: 4, verse: 148), (surah: 5, verse: 82), (surah: 6, verse: 111), (surah: 7, verse: 88), (surah: 8, verse: 41),
  (surah: 9, verse: 93), (surah: 11, verse: 6), (surah: 12, verse: 53), (surah: 15, verse: 1), (surah: 17, verse: 1),
  (surah: 18, verse: 75), (surah: 21, verse: 1), (surah: 23, verse: 1), (surah: 25, verse: 21), (surah: 27, verse: 56),
  (surah: 29, verse: 46), (surah: 33, verse: 31), (surah: 36, verse: 28), (surah: 39, verse: 32), (surah: 41, verse: 47),
  (surah: 46, verse: 1), (surah: 51, verse: 31), (surah: 58, verse: 1), (surah: 67, verse: 1), (surah: 78, verse: 1),
];

/// The first and last page of juz [n]. A juz that starts in the middle of a page shares that page
/// with the one before.
({int first, int last}) juzPages(MushafIndex index, int n) {
  final first = index.pageOf(juzStarts[n - 1]);
  if (n == 30) return (first: first, last: index.pages);
  final next = index.pageOf(juzStarts[n]);
  return (first: first, last: index.starts[next - 1] == juzStarts[n] ? next - 1 : next);
}

class Juz {
  const Juz(this.n, this.who, this.pages, this.done);
  final int n, pages;
  final String? who;
  final bool done;
  bool get begun => done || pages > 0;
}

class Khatm {
  Khatm(Json j)
      : id = jString(j, 'id'),
        me = jString(j, 'me'),
        owner = jString(j, 'owner'),
        name = jString(j, 'name'),
        open = jString(j, 'phase') == 'open',
        message = jString(j, 'message'),
        members = <String, String>{for (final m in jList(j, 'members')) jString(m, 'id'): jString(m, 'name')},
        juz = <Juz>[
          for (final x in jList(j, 'juz'))
            Juz(jInt(x, 'n'), jStringOrNull(x, 'who'), jInt(x, 'pages'), x['done'] == true),
        ];

  final String id, me, owner, name, message;
  final bool open;

  /// In the order they joined.
  final Map<String, String> members;
  final List<Juz> juz;

  bool get boss => owner == me;
  int get done => juz.where((j) => j.done).length;
  bool get complete => done == 30;
  List<Juz> of(String who) => juz.where((j) => j.who == who).toList();

  /// The juz to open next: the one begun, else the first not read.
  Juz? get mine {
    final left = of(me).where((j) => !j.done);
    return left.where((j) => j.begun).firstOrNull ?? left.firstOrNull;
  }
}

/// "Juz 1 à 10, 14": what someone has to read, written plainly.
String juzRuns(BuildContext context, Iterable<int> list) {
  final n = list.toList()..sort();
  final runs = <String>[];
  for (var i = 0; i < n.length;) {
    var j = i;
    while (j + 1 < n.length && n[j + 1] == n[j] + 1) {
      j++;
    }
    runs.add(i == j ? '${n[i]}' : '${n[i]} – ${n[j]}');
    i = j + 1;
  }
  return context.l10n.khatmJuz(runs.join(', '));
}
