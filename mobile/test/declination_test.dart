import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/features/learn/data/declination.dart';

void main() {
  // Reference values: pygeomag with the same WMM2025 table, sea level, 2027.0.
  const expected = <(String, double, double, double)>[
    ('Montreal', 45.5019, -73.5674, -13.57),
    ('Dakar', 14.6928, -17.4467, -5.73),
    ('Paris', 48.8566, 2.3522, 2.12),
    ('Tokyo', 35.6762, 139.6503, -7.95),
    ('Sao Paulo', -23.55, -46.63, -21.91),
    ('Anchorage', 61.2, -149.9, 13.92),
  ];
  for (final (name, lat, lng, d) in expected) {
    test('magnetic declination in $name', () {
      expect(magneticDeclination(lat, lng, at: DateTime.utc(2027)), closeTo(d, 0.03));
    });
  }
}
