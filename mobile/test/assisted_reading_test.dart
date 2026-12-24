import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/features/learn/presentation/assisted.dart';
import 'package:nafar/features/learn/presentation/dhikr.dart';

void main() {
  test('Part individuelle de chaque invocation', () {
    const ids = <String>['a','b','c','d','e'];
    expect(dhikrShares(100,ids,0).values.toList(), <int>[20,20,20,20,20]);
    expect(dhikrShares(100,ids.skip(1),1).values.toList(), <int>[25,25,25,25]);
    expect(dhikrShares(100,ids.take(3),2).values.toList(), <int>[33,33,34]);
    expect(dhikrShares(100,<String>['a','b','a'],0), <String,int>{'a':50,'b':50});
    expect(dhikrShares(3,ids,0), isEmpty);
  });
  test('Les cinq prières et leurs postures', () {
    expect(cycles.values.toList(), <int>[2,4,4,3,4]);
    for (final count in cycles.values) {
      final cues = lesson(count);
      expect(cues.where((c) => c.image == 's5').length, count * 2);
      expect(cues.where((c) => c.surah == 1).length, count * 7);
      expect(cues.where((c) => c.surah == 112).length, 8);
      expect(cues.where((c) => c.title == 'Tashahhud').length, count == 2 ? 1 : 2);
      expect(cues.last.image, 's9b');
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
