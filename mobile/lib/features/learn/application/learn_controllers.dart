import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/prayer_times.dart';

/// "Now", overridable in tests.
final clockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// The city of the prayer times, kept on the phone (Dakar by default).
class PrayerCityController extends StateNotifier<PrayerCity> {
  PrayerCityController() : super(prayerCities.first) {
    _load();
  }

  static const _key = 'nafar.prayer_city';

  Future<void> _load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final id = sp.getString(_key);
      if (id != null && mounted) state = prayerCityById(id);
    } catch (_) {
      // No storage (tests, private browsing): stay on the default.
    }
  }

  Future<void> select(PrayerCity city) async {
    state = city;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, city.id);
    } catch (_) {}
  }
}

final prayerCityProvider =
    StateNotifierProvider<PrayerCityController, PrayerCity>((_) => PrayerCityController());

/// Today's and tomorrow's times for the chosen city, and the next prayer.
class PrayerSchedule {
  const PrayerSchedule({required this.city, required this.today, required this.tomorrow, required this.now});

  final PrayerCity city;
  final PrayerDay today;
  final PrayerDay tomorrow;
  final DateTime now;

  Prayer? get next => today.nextAfter(now.toUtc());

  Duration? get untilNext {
    final n = next;
    return n == null ? null : today.times[n]!.difference(now.toUtc());
  }
}

PrayerSchedule prayerSchedule(PrayerCity city, DateTime now) {
  final local = city.local(now.toUtc());
  final day = DateTime.utc(local.year, local.month, local.day);
  return PrayerSchedule(
    city: city,
    today: prayerTimes(city, day),
    tomorrow: prayerTimes(city, day.add(const Duration(days: 1))),
    now: now,
  );
}
