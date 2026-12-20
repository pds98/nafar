import 'dart:math' as math;

/// The five daily prayers, in order.
enum Prayer { subh, dhuhr, asr, maghrib, isha }

/// A city offered in the prayer-times picker. Times are shown in the city's
/// own clock (standard offset + daylight saving rule), not the phone's.
class PrayerCity {
  const PrayerCity(this.id, this.name, this.lat, this.lng, this.utcOffset, [this.dst = Dst.none]);

  final String id;
  final String name;
  final double lat;
  final double lng;

  /// Standard offset from UTC, in hours.
  final int utcOffset;
  final Dst dst;

  /// Offset from UTC (hours) in force at [utc].
  int offsetAt(DateTime utc) => utcOffset + (dst.isSummer(utc) ? 1 : 0);

  /// The city's wall-clock time for [utc].
  DateTime local(DateTime utc) => utc.toUtc().add(Duration(hours: offsetAt(utc)));
}

/// Daylight saving rules used by the cities below.
enum Dst {
  none,

  /// European Union: last Sunday of March 01:00 UTC to last Sunday of October 01:00 UTC.
  europe,

  /// United States and Canada: second Sunday of March 2:00 local to first
  /// Sunday of November 2:00 local (Eastern time: 07:00 and 06:00 UTC).
  northAmericaEastern;

  bool isSummer(DateTime utc) {
    final t = utc.toUtc();
    switch (this) {
      case Dst.none:
        return false;
      case Dst.europe:
        final start = DateTime.utc(t.year, 3, _lastSunday(t.year, 3), 1);
        final end = DateTime.utc(t.year, 10, _lastSunday(t.year, 10), 1);
        return !t.isBefore(start) && t.isBefore(end);
      case Dst.northAmericaEastern:
        final start = DateTime.utc(t.year, 3, _nthSunday(t.year, 3, 2), 7);
        final end = DateTime.utc(t.year, 11, _nthSunday(t.year, 11, 1), 6);
        return !t.isBefore(start) && t.isBefore(end);
    }
  }

  static int _lastSunday(int year, int month) {
    final last = DateTime.utc(year, month + 1, 0);
    return last.day - (last.weekday % 7);
  }

  static int _nthSunday(int year, int month, int n) {
    final first = DateTime.utc(year, month, 1);
    final firstSunday = 1 + (7 - first.weekday) % 7;
    return firstSunday + 7 * (n - 1);
  }
}

/// Senegal first, then the big diaspora cities.
const prayerCities = <PrayerCity>[
  PrayerCity('dakar', 'Dakar', 14.6928, -17.4467, 0),
  PrayerCity('touba', 'Touba', 14.8500, -15.8833, 0),
  PrayerCity('thies', 'Thiès', 14.7910, -16.9359, 0),
  PrayerCity('saint-louis', 'Saint-Louis', 16.0179, -16.4896, 0),
  PrayerCity('kaolack', 'Kaolack', 14.1652, -16.0726, 0),
  PrayerCity('tivaouane', 'Tivaouane', 14.9500, -16.8167, 0),
  PrayerCity('ziguinchor', 'Ziguinchor', 12.5681, -16.2719, 0),
  PrayerCity('paris', 'Paris', 48.8566, 2.3522, 1, Dst.europe),
  PrayerCity('milan', 'Milan', 45.4642, 9.1900, 1, Dst.europe),
  PrayerCity('madrid', 'Madrid', 40.4168, -3.7038, 1, Dst.europe),
  PrayerCity('montreal', 'Montréal', 45.5019, -73.5674, -5, Dst.northAmericaEastern),
  PrayerCity('new-york', 'New York', 40.7128, -74.0060, -5, Dst.northAmericaEastern),
  PrayerCity('makkah', 'La Mecque · Makkah', 21.4225, 39.8262, 3),
];

PrayerCity prayerCityById(String? id) =>
    prayerCities.firstWhere((c) => c.id == id, orElse: () => prayerCities.first);

/// One day of prayer times, as UTC instants.
class PrayerDay {
  const PrayerDay({required this.times, required this.sunrise});

  final Map<Prayer, DateTime> times;
  final DateTime sunrise;

  /// The next prayer at or after [nowUtc] today, or null after Isha.
  Prayer? nextAfter(DateTime nowUtc) {
    for (final p in Prayer.values) {
      if (!times[p]!.isBefore(nowUtc)) return p;
    }
    return null;
  }
}

/// Astronomical prayer times (Muslim World League angles: dawn 18°, night
/// 17°; Asr when a shadow equals its object plus the noon shadow, as in the
/// Maliki, Shafi'i and Hanbali schools). Accurate to a few minutes; where the
/// sun never goes 18° below the horizon (Paris in June) the dawn and night
/// times use the "angle-based" share of the night.
PrayerDay prayerTimes(PrayerCity city, DateTime localDate) {
  final date = DateTime.utc(localDate.year, localDate.month, localDate.day);
  // Julian day at local noon of that date.
  final jd = _julian(date.year, date.month, date.day) + 0.5 - city.lng / 360.0;
  final d = jd - 2451545.0;

  double rad(double x) => x * math.pi / 180;
  double deg(double x) => x * 180 / math.pi;
  double fixAngle(double a) => a - 360 * (a / 360).floorToDouble();
  double fixHour(double h) => h - 24 * (h / 24).floorToDouble();

  final g = fixAngle(357.529 + 0.98560028 * d);
  final q = fixAngle(280.459 + 0.98564736 * d);
  final l = fixAngle(q + 1.915 * math.sin(rad(g)) + 0.020 * math.sin(rad(2 * g)));
  final e = 23.439 - 0.00000036 * d;
  final ra = fixHour(deg(math.atan2(math.cos(rad(e)) * math.sin(rad(l)), math.cos(rad(l)))) / 15);
  final decl = deg(math.asin(math.sin(rad(e)) * math.sin(rad(l))));
  var eqt = q / 15 - ra;
  eqt -= 24 * (eqt / 24).roundToDouble();

  // Hours (UTC) of solar noon.
  final noon = 12 - city.lng / 15 - eqt;
  final lat = city.lat;

  /// Hours between noon and the moment the sun is [angle]° below the horizon (NaN if never).
  double sunAngleTime(double angle) {
    final c = (-math.sin(rad(angle)) - math.sin(rad(decl)) * math.sin(rad(lat))) /
        (math.cos(rad(decl)) * math.cos(rad(lat)));
    return c.abs() > 1 ? double.nan : deg(math.acos(c)) / 15;
  }

  double asrTime() {
    final altitude = -deg(math.atan(1 / (1 + math.tan(rad((lat - decl).abs())))));
    return sunAngleTime(altitude);
  }

  final half = sunAngleTime(0.833);
  final sunrise = noon - half;
  final sunset = noon + half;
  final night = 24 - (sunset - sunrise);

  var fajr = noon - sunAngleTime(18);
  var isha = noon + sunAngleTime(17);
  // Angle-based high-latitude rule: never earlier/later than angle/60 of the night.
  final maxFajr = night * 18 / 60, maxIsha = night * 17 / 60;
  if (fajr.isNaN || sunrise - fajr > maxFajr) fajr = sunrise - maxFajr;
  if (isha.isNaN || isha - sunset > maxIsha) isha = sunset + maxIsha;

  DateTime at(double hours) => date.add(Duration(seconds: (hours * 3600).round()));

  return PrayerDay(
    sunrise: at(sunrise),
    times: <Prayer, DateTime>{
      Prayer.subh: at(fajr),
      // A couple of minutes after the zenith, as timetables do.
      Prayer.dhuhr: at(noon + 2 / 60),
      Prayer.asr: at(noon + asrTime()),
      Prayer.maghrib: at(sunset + 1 / 60),
      Prayer.isha: at(isha),
    },
  );
}

double _julian(int year, int month, int day) {
  if (month <= 2) {
    year -= 1;
    month += 12;
  }
  final a = (year / 100).floor();
  final b = 2 - a + (a / 4).floor();
  return (365.25 * (year + 4716)).floorToDouble() +
      (30.6001 * (month + 1)).floorToDouble() +
      day +
      b -
      1524.5;
}
