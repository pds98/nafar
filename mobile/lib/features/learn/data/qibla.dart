import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'qibla_web_sensors_stub.dart' if (dart.library.js_interop) 'qibla_web_sensors.dart' as web_sensors;

/// The Kaaba, Mecca.
const kaabaLat = 21.422487;
const kaabaLng = 39.826206;

double _rad(double d) => d * math.pi / 180;
double _deg(double r) => r * 180 / math.pi;

/// Normalises an angle to 0..360.
double norm360(double a) => (a % 360 + 360) % 360;

/// Normalises an angle to -180..180 (negative = to the left).
double norm180(double a) {
  final n = norm360(a);
  return n > 180 ? n - 360 : n;
}

/// Great-circle direction of the Kaaba from a place, in degrees clockwise from true north.
double qiblaBearing(double lat, double lng) {
  final p1 = _rad(lat);
  final p2 = _rad(kaabaLat);
  final dl = _rad(kaabaLng - lng);
  final y = math.sin(dl) * math.cos(p2);
  final x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl);
  return norm360(_deg(math.atan2(y, x)));
}

/// Distance to the Kaaba along the Earth, in km.
double kaabaDistanceKm(double lat, double lng) {
  final p1 = _rad(lat);
  final p2 = _rad(kaabaLat);
  final dp = p2 - p1;
  final dl = _rad(kaabaLng - lng);
  final a = math.pow(math.sin(dp / 2), 2) + math.cos(p1) * math.cos(p2) * math.pow(math.sin(dl / 2), 2);
  return 6371.0 * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// Number of pictures of the turning 3D figure (one every 10 degrees).
const qiblaFrames = 36;

String qiblaFrameAsset(int i, [String dir = '']) =>
    'assets/images/learn/qibla/${dir}q${i.toString().padLeft(2, '0')}.webp';

/// Where the figure must face on screen. [relative] is the Qibla direction from the top of the phone
/// (0 = straight ahead, 90 = to the right). Straight ahead the figure is seen from behind, facing Mecca,
/// as if you prayed behind him. Returns the two nearest pictures and how much of the second to blend in.
(int, int, double) qiblaFrameFor(double relative) {
  final yaw = norm360(180 - relative);
  final f = yaw / (360 / qiblaFrames);
  final a = f.floor() % qiblaFrames;
  return (a, (a + 1) % qiblaFrames, f - f.floorToDouble());
}

/// Smooths noisy compass readings, taking the 359 -> 0 jump into account.
double smoothAngle(double previous, double next, double factor) =>
    norm360(previous + norm180(next - previous) * factor);

/// The phone's heading (degrees from north) and tilt, from its sensors. Replaced in tests.
abstract class PhoneSensors {
  /// Headings, or null values when the phone has no compass.
  Stream<double?> headings();

  /// True when [headings] count from magnetic north: the screen then adds the local declination.
  bool get magneticNorth;

  /// Tilt left/right and forward/back, roughly -1..1.
  Stream<(double, double)> tilt();

  /// The phone's position, or null (refused, unavailable): then the prayer-times city is used.
  Future<({double lat, double lng})?> position();

  /// True where the system needs one tap before the compass works (iPhone Safari).
  bool get needsCompassTap;

  /// Ask for the compass (call it from a tap). True when allowed.
  Future<bool> requestCompass();
}

class DevicePhoneSensors implements PhoneSensors {
  const DevicePhoneSensors();

  @override
  Stream<double?> headings() {
    if (kIsWeb) return web_sensors.webHeadings();
    final events = FlutterCompass.events;
    if (events == null) return Stream<double?>.value(null);
    // The iPhone answers -1 while it has no right to the position: that is not a direction.
    return events.map((e) {
      final h = e.heading;
      return h == null || (_iPhone && h < 0) ? null : norm360(h);
    });
  }

  static bool get _iPhone => defaultTargetPlatform == TargetPlatform.iOS;

  /// The iPhone app gives true north. Browsers and Android give what the magnet shows.
  @override
  bool get magneticNorth => kIsWeb || !_iPhone;

  @override
  Stream<(double, double)> tilt() => accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval)
      .map((e) => ((-e.x / 9.81).clamp(-1.0, 1.0), (e.y / 9.81).clamp(-1.0, 1.0)))
      .handleError((Object _) {});

  @override
  Future<({double lat, double lng})?> position() async {
    if (kIsWeb) return web_sensors.webPosition();
    try {
      var allowed = await Geolocator.checkPermission();
      if (allowed == LocationPermission.denied) allowed = await Geolocator.requestPermission();
      if (allowed != LocationPermission.whileInUse && allowed != LocationPermission.always) return null;
      // A few kilometres change nothing to the direction: a position of the last ten minutes is enough.
      final last = await Geolocator.getLastKnownPosition();
      final recent = last != null && DateTime.now().difference(last.timestamp) < const Duration(minutes: 10);
      final p = recent
          ? last
          : await Geolocator.getCurrentPosition(
              locationSettings:
                  const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 15)));
      return (lat: p.latitude, lng: p.longitude);
    } on Object {
      return null; // position switched off, no signal: the prayer-times city is used
    }
  }

  @override
  bool get needsCompassTap => kIsWeb && web_sensors.webNeedsCompassTap();

  @override
  Future<bool> requestCompass() => kIsWeb ? web_sensors.webRequestCompass() : Future.value(true);
}

final phoneSensorsProvider = Provider<PhoneSensors>((_) => const DevicePhoneSensors());
