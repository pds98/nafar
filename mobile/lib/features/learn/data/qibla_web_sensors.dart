import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Browser compass and position for the Qibla (the app runs as a web app on phones).
/// Android Chrome gives an absolute orientation; iPhone Safari gives webkitCompassHeading after one
/// tap that allows motion and orientation (Apple requires that tap).

extension type _IosOrientation(JSObject _) implements JSObject {
  external double? get webkitCompassHeading;
}

bool _iosPermissionApi() {
  final ctor = globalContext['DeviceOrientationEvent'];
  return ctor != null && ctor.isA<JSObject>() && (ctor as JSObject).has('requestPermission');
}

bool webNeedsCompassTap() => _iosPermissionApi();

Future<bool> webRequestCompass() async {
  if (!_iosPermissionApi()) return true;
  try {
    final ctor = globalContext['DeviceOrientationEvent']! as JSObject;
    final result = await (ctor.callMethod<JSPromise<JSString>>('requestPermission'.toJS)).toDart;
    return result.toDart == 'granted';
  } catch (_) {
    return false;
  }
}

Stream<double?> webHeadings() {
  late final StreamController<double?> out;
  JSFunction? absolute;
  JSFunction? relative;
  var gotAbsolute = false;
  out = StreamController<double?>(
    onListen: () {
      absolute = ((web.Event e) {
        final o = e as web.DeviceOrientationEvent;
        final alpha = o.alpha;
        if (alpha == null) return;
        gotAbsolute = true;
        out.add((360 - alpha) % 360);
      }).toJS;
      relative = ((web.Event e) {
        final ios = _IosOrientation(e as JSObject).webkitCompassHeading;
        if (ios != null) {
          out.add(ios % 360);
          return;
        }
        final o = e as web.DeviceOrientationEvent;
        if (!gotAbsolute && o.absolute && o.alpha != null) out.add((360 - o.alpha!) % 360);
      }).toJS;
      web.window.addEventListener('deviceorientationabsolute', absolute);
      web.window.addEventListener('deviceorientation', relative);
    },
    onCancel: () {
      if (absolute != null) web.window.removeEventListener('deviceorientationabsolute', absolute);
      if (relative != null) web.window.removeEventListener('deviceorientation', relative);
    },
  );
  return out.stream;
}

/// The phone's position from the browser (asks the person once); null if refused or unavailable.
Future<({double lat, double lng})?> webPosition() {
  final done = Completer<({double lat, double lng})?>();
  try {
    web.window.navigator.geolocation.getCurrentPosition(
      ((web.GeolocationPosition p) {
        if (!done.isCompleted) done.complete((lat: p.coords.latitude, lng: p.coords.longitude));
      }).toJS,
      ((web.GeolocationPositionError _) {
        if (!done.isCompleted) done.complete(null);
      }).toJS,
      web.PositionOptions(enableHighAccuracy: false, maximumAge: 600000, timeout: 15000),
    );
  } catch (_) {
    if (!done.isCompleted) done.complete(null);
  }
  return done.future.timeout(const Duration(seconds: 20), onTimeout: () => null);
}
