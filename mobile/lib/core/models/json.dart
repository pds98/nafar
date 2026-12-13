/// Small helpers for defensive JSON parsing (strict-casts friendly).
typedef Json = Map<String, dynamic>;

String jString(Json j, String key, [String fallback = '']) {
  final v = j[key];
  if (v == null) return fallback;
  return v.toString();
}

String? jStringOrNull(Json j, String key) {
  final v = j[key];
  return v?.toString();
}

int jInt(Json j, String key, [int fallback = 0]) {
  final v = j[key];
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

int? jIntOrNull(Json j, String key) {
  final v = j[key];
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

DateTime? jDate(Json j, String key) {
  final v = j[key];
  if (v is String) return DateTime.tryParse(v)?.toLocal();
  return null;
}

List<Json> jList(Json j, String key) {
  final v = j[key];
  if (v is List) return v.whereType<Map<String, dynamic>>().toList();
  return const <Json>[];
}

Json jMap(Json j, String key) {
  final v = j[key];
  if (v is Map<String, dynamic>) return v;
  return const <String, dynamic>{};
}

/// Coerces a decoded JSON response body into a list of objects.
List<Json> asJsonList(Object? data) {
  if (data is List) return data.whereType<Map<String, dynamic>>().toList();
  // Tolerate paginated envelopes such as {"items": [...]}.
  if (data is Map<String, dynamic>) {
    final items = data['items'] ?? data['results'] ?? data['data'];
    if (items is List) return items.whereType<Map<String, dynamic>>().toList();
  }
  return const <Json>[];
}

Json asJson(Object? data) {
  if (data is Map<String, dynamic>) return data;
  return const <String, dynamic>{};
}

double? jDoubleOrNull(Json j, String key) {
  final v = j[key];
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

bool jBool(Json j, String key, [bool fallback = false]) {
  final v = j[key];
  if (v is bool) return v;
  return fallback;
}
