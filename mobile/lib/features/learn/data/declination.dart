import 'dart:math' as math;

// Angle between the magnetic north a compass shows and true north, from the World Magnetic Model 2025
// (NOAA/BGS, public domain, valid until the end of 2029: replace the table then). The Qibla is counted from
// true north, and the gap is large in places: about 14 degrees in Montreal.

/// n, m, g, h, then the yearly change of g and h (nanotesla).
const _wmm2025 = <List<double>>[
  [1, 0, -29351.8, 0, 12, 0],
  [1, 1, -1410.8, 4545.4, 9.7, -21.5],
  [2, 0, -2556.6, 0, -11.6, 0],
  [2, 1, 2951.1, -3133.6, -5.2, -27.7],
  [2, 2, 1649.3, -815.1, -8, -12.1],
  [3, 0, 1361, 0, -1.3, 0],
  [3, 1, -2404.1, -56.6, -4.2, 4],
  [3, 2, 1243.8, 237.5, 0.4, -0.3],
  [3, 3, 453.6, -549.5, -15.6, -4.1],
  [4, 0, 895, 0, -1.6, 0],
  [4, 1, 799.5, 278.6, -2.4, -1.1],
  [4, 2, 55.7, -133.9, -6, 4.1],
  [4, 3, -281.1, 212, 5.6, 1.6],
  [4, 4, 12.1, -375.6, -7, -4.4],
  [5, 0, -233.2, 0, 0.6, 0],
  [5, 1, 368.9, 45.4, 1.4, -0.5],
  [5, 2, 187.2, 220.2, 0, 2.2],
  [5, 3, -138.7, -122.9, 0.6, 0.4],
  [5, 4, -142, 43, 2.2, 1.7],
  [5, 5, 20.9, 106.1, 0.9, 1.9],
  [6, 0, 64.4, 0, -0.2, 0],
  [6, 1, 63.8, -18.4, -0.4, 0.3],
  [6, 2, 76.9, 16.8, 0.9, -1.6],
  [6, 3, -115.7, 48.8, 1.2, -0.4],
  [6, 4, -40.9, -59.8, -0.9, 0.9],
  [6, 5, 14.9, 10.9, 0.3, 0.7],
  [6, 6, -60.7, 72.7, 0.9, 0.9],
  [7, 0, 79.5, 0, -0, 0],
  [7, 1, -77, -48.9, -0.1, 0.6],
  [7, 2, -8.8, -14.4, -0.1, 0.5],
  [7, 3, 59.3, -1, 0.5, -0.8],
  [7, 4, 15.8, 23.4, -0.1, 0],
  [7, 5, 2.5, -7.4, -0.8, -1],
  [7, 6, -11.1, -25.1, -0.8, 0.6],
  [7, 7, 14.2, -2.3, 0.8, -0.2],
  [8, 0, 23.2, 0, -0.1, 0],
  [8, 1, 10.8, 7.1, 0.2, -0.2],
  [8, 2, -17.5, -12.6, 0, 0.5],
  [8, 3, 2, 11.4, 0.5, -0.4],
  [8, 4, -21.7, -9.7, -0.1, 0.4],
  [8, 5, 16.9, 12.7, 0.3, -0.5],
  [8, 6, 15, 0.7, 0.2, -0.6],
  [8, 7, -16.8, -5.2, -0, 0.3],
  [8, 8, 0.9, 3.9, 0.2, 0.2],
  [9, 0, 4.6, 0, -0, 0],
  [9, 1, 7.8, -24.8, -0.1, -0.3],
  [9, 2, 3, 12.2, 0.1, 0.3],
  [9, 3, -0.2, 8.3, 0.3, -0.3],
  [9, 4, -2.5, -3.3, -0.3, 0.3],
  [9, 5, -13.1, -5.2, 0, 0.2],
  [9, 6, 2.4, 7.2, 0.3, -0.1],
  [9, 7, 8.6, -0.6, -0.1, -0.2],
  [9, 8, -8.7, 0.8, 0.1, 0.4],
  [9, 9, -12.9, 10, -0.1, 0.1],
  [10, 0, -1.3, 0, 0.1, 0],
  [10, 1, -6.4, 3.3, 0, 0],
  [10, 2, 0.2, 0, 0.1, -0],
  [10, 3, 2, 2.4, 0.1, -0.2],
  [10, 4, -1, 5.3, -0, 0.1],
  [10, 5, -0.6, -9.1, -0.3, -0.1],
  [10, 6, -0.9, 0.4, 0, 0.1],
  [10, 7, 1.5, -4.2, -0.1, 0],
  [10, 8, 0.9, -3.8, -0.1, -0.1],
  [10, 9, -2.7, 0.9, -0, 0.2],
  [10, 10, -3.9, -9.1, -0, -0],
  [11, 0, 2.9, 0, 0, 0],
  [11, 1, -1.5, 0, -0, -0],
  [11, 2, -2.5, 2.9, 0, 0.1],
  [11, 3, 2.4, -0.6, 0, -0],
  [11, 4, -0.6, 0.2, 0, 0.1],
  [11, 5, -0.1, 0.5, -0.1, -0],
  [11, 6, -0.6, -0.3, 0, -0],
  [11, 7, -0.1, -1.2, -0, 0.1],
  [11, 8, 1.1, -1.7, -0.1, -0],
  [11, 9, -1, -2.9, -0.1, 0],
  [11, 10, -0.2, -1.8, -0.1, 0],
  [11, 11, 2.6, -2.3, -0.1, 0],
  [12, 0, -2, 0, 0, 0],
  [12, 1, -0.2, -1.3, 0, -0],
  [12, 2, 0.3, 0.7, -0, 0],
  [12, 3, 1.2, 1, -0, -0.1],
  [12, 4, -1.3, -1.4, -0, 0.1],
  [12, 5, 0.6, -0, -0, -0],
  [12, 6, 0.6, 0.6, 0.1, -0],
  [12, 7, 0.5, -0.1, -0, -0],
  [12, 8, -0.1, 0.8, 0, 0],
  [12, 9, -0.4, 0.1, 0, -0],
  [12, 10, -0.2, -1, -0.1, -0],
  [12, 11, -1.3, 0.1, -0, 0],
  [12, 12, -0.7, 0.2, -0.1, -0.1],
];

/// Degrees to add to a compass heading to count it from true north (east positive), at sea level.
double magneticDeclination(double lat, double lng, {DateTime? at}) {
  final date = at ?? DateTime.now();
  final years = (date.difference(DateTime.utc(2025)).inHours / 24 / 365.25).clamp(0.0, 5.0);
  // Ellipsoid (WGS 84) to the sphere used by the model. Not exactly at a pole, where east has no meaning.
  final phi = lat.clamp(-89.99, 89.99) * math.pi / 180;
  final lambda = lng * math.pi / 180;
  const a = 6378.137, f = 1 / 298.257223563, e2 = f * (2 - f);
  final rc = a / math.sqrt(1 - e2 * math.sin(phi) * math.sin(phi));
  final p = rc * math.cos(phi), z = rc * (1 - e2) * math.sin(phi);
  final r = math.sqrt(p * p + z * z);
  final s = z / r, c = p / r; // sine and cosine of the geocentric latitude

  // Schmidt semi-normalised Legendre functions and their derivative with latitude.
  const size = 13;
  final leg = List<List<double>>.generate(size, (_) => List<double>.filled(size, 0));
  final dLeg = List<List<double>>.generate(size, (_) => List<double>.filled(size, 0));
  leg[0][0] = 1;
  for (var n = 1; n < size; n++) {
    for (var m = 0; m <= n; m++) {
      if (n == m) {
        final k = n == 1 ? 1.0 : math.sqrt((2 * n - 1) / (2 * n));
        leg[n][n] = k * c * leg[n - 1][n - 1];
        dLeg[n][n] = k * (c * dLeg[n - 1][n - 1] - s * leg[n - 1][n - 1]);
      } else {
        final k = math.sqrt((n * n - m * m).toDouble());
        final j = n > 1 ? math.sqrt(((n - 1) * (n - 1) - m * m).toDouble()) : 0.0;
        final before = n > 1 ? leg[n - 2][m] : 0.0;
        final dBefore = n > 1 ? dLeg[n - 2][m] : 0.0;
        leg[n][m] = ((2 * n - 1) * s * leg[n - 1][m] - j * before) / k;
        dLeg[n][m] = ((2 * n - 1) * (s * dLeg[n - 1][m] + c * leg[n - 1][m]) - j * dBefore) / k;
      }
    }
  }

  var north = 0.0, east = 0.0, down = 0.0;
  for (final row in _wmm2025) {
    final n = row[0].toInt(), m = row[1].toInt();
    final g = row[2] + years * row[4], h = row[3] + years * row[5];
    final cosM = math.cos(m * lambda), sinM = math.sin(m * lambda);
    final scale = math.pow(6371.2 / r, n + 2).toDouble();
    north -= scale * (g * cosM + h * sinM) * dLeg[n][m];
    east += scale * m * (g * sinM - h * cosM) * leg[n][m] / c;
    down -= scale * (n + 1) * (g * cosM + h * sinM) * leg[n][m];
  }
  // Back from the sphere to the local horizon.
  final tiltBack = math.atan2(s, c) - phi;
  final x = north * math.cos(tiltBack) - down * math.sin(tiltBack);
  return math.atan2(east, x) * 180 / math.pi;
}
