import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import 'locale_controller.dart';

/// Locale-aware formatting helpers.
abstract final class Fmt {
  static String dateTime(BuildContext context, DateTime? dt) {
    if (dt == null) return '—';
    final locale = intlLocaleFor(Localizations.localeOf(context));
    return DateFormat.yMMMMEEEEd(locale).add_Hm().format(dt);
  }

  static String shortDateTime(BuildContext context, DateTime? dt) {
    if (dt == null) return '—';
    final locale = intlLocaleFor(Localizations.localeOf(context));
    return DateFormat.yMMMd(locale).add_Hm().format(dt);
  }
}

/// Splits a duration into days/hours/minutes/seconds (never negative).
({int days, int hours, int minutes, int seconds}) splitDuration(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  return (
    days: s ~/ 86400,
    hours: (s % 86400) ~/ 3600,
    minutes: (s % 3600) ~/ 60,
    seconds: s % 60,
  );
}

/// Compact "2 j 03 h 15 min" style string, with localized unit suffixes.
String compactDuration(
  Duration d, {
  required String dayUnit,
  required String hourUnit,
  required String minuteUnit,
}) {
  final p = splitDuration(d);
  String two(int n) => n.toString().padLeft(2, '0');
  if (p.days > 0) {
    return '${p.days} $dayUnit ${two(p.hours)} $hourUnit ${two(p.minutes)} $minuteUnit';
  }
  return '${two(p.hours)} $hourUnit ${two(p.minutes)} $minuteUnit';
}
