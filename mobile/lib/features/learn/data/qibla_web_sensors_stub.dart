/// Outside the browser the phone's own compass plugin is used (see qibla.dart).
bool webNeedsCompassTap() => false;

Future<bool> webRequestCompass() async => true;

Stream<double?> webHeadings() => const Stream<double?>.empty();

Future<({double lat, double lng})?> webPosition() async => null;
