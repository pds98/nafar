import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/l10n/l10n.dart';
import 'package:nafar/features/learn/presentation/assisted.dart';
import 'package:nafar/features/learn/presentation/dhikr.dart';

void main() {
  test('Chaque dhikr est partagé séparément entre les personnes', () {
    List<List<int>> parts(List<DhikrItem> plan, List<String> who) =>
        <List<int>>[for (final s in dhikrSplit(plan, who)) s.values.toList()];
    const four = <String>['a', 'b', 'c', 'd'];
    expect(parts(const <DhikrItem>[DhikrItem('x', 100), DhikrItem('y', 100)], four.sublist(2)), <List<int>>[
      <int>[50, 50],
      <int>[50, 50],
    ]);
    expect(parts(const <DhikrItem>[DhikrItem('x', 1000)], four), <List<int>>[
      <int>[250, 250, 250, 250],
    ]);
    // Uneven: the extra one is not always for the same person.
    expect(parts(const <DhikrItem>[DhikrItem('x', 100), DhikrItem('y', 100)], four.sublist(1)), <List<int>>[
      <int>[34, 33, 33],
      <int>[33, 34, 33],
    ]);
    // Only some people: those with the least to do; or exactly those chosen.
    final some = dhikrSplit(const <DhikrItem>[
      DhikrItem('x', 10, people: <String>['a', 'b']),
      DhikrItem('y', 10, n: 2),
      DhikrItem('z', 3),
    ], four);
    expect(some[0], <String, int>{'a': 5, 'b': 5});
    expect(some[1], <String, int>{'c': 5, 'd': 5});
    expect(some[2].values, everyElement(1));
    expect(some[2].length, 3); // never an empty share
    // The number of people erased while typing: nothing to share yet, and no crash.
    expect(dhikrSplit(const <DhikrItem>[DhikrItem('x', 100)], const <String>[]).single, isEmpty);
  });
  test('Les cinq prières et leurs postures', () {
    expect(cycles.values.toList(), <int>[2,4,4,3,4]);
    for (final count in cycles.values) {
      final cues = lesson(count);
      expect(cues.where((c) => c.image == 's5').length, count * 2);
      expect(cues.where((c) => c.surah == 1).length, count * 7);
      expect(cues.where((c) => c.surah == 112).length, 8);
      expect(cues.where((c) => c.step == CueStep.tashahhud).length, count == 2 ? 1 : 2);
      expect(cues.last.image, 's9b');
    }
  });
  test('Chaque geste a un nom dans chaque langue', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      for (final step in CueStep.values) {
        expect(step.label(l), isNotEmpty, reason: '$locale $step'); // also an answer of the practice quiz
      }
    }
  });
  test('Bornes Hafs', () {
    expect(verseAt(1), (surah:1, verse:1));
    expect(verseAt(6236), (surah:114, verse:6));
    expect(verseStart('juz',31),6237);
    expect(verseStart('hizb',61),6237);
    expect(rangeText('verse',7,2),'1:7 → 2:1');
    for (var j = 1; j <= 30; j++) {
      expect(verseStart('juz',j),verseStart('hizb',2*j-1));
    }
  });
}
