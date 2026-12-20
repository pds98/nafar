import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../application/learn_controllers.dart';
import '../data/prayer_times.dart';
import 'learn_widgets.dart';

/// Today's five prayers for the chosen city, the next one highlighted, then when each is prayed.
class PrayerTimesScreen extends ConsumerStatefulWidget {
  const PrayerTimesScreen({super.key});

  @override
  ConsumerState<PrayerTimesScreen> createState() => _PrayerTimesScreenState();
}

class _PrayerTimesScreenState extends ConsumerState<PrayerTimesScreen> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final city = ref.watch(prayerCityProvider);
    final s = prayerSchedule(city, ref.watch(clockProvider)());
    final next = s.next;
    String at(DateTime t) => hhmm(city.local(t));

    Widget row(String name, DateTime t, {bool highlight = false, bool muted = false, Key? key}) => Container(
          key: key,
          margin: const EdgeInsets.only(bottom: NafarSpacing.xs),
          padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.lg, vertical: NafarSpacing.md),
          decoration: BoxDecoration(
            color: highlight ? NafarBrand.sage : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(children: <Widget>[
            Expanded(
              child: Text(name,
                  style: TextStyle(
                    fontSize: muted ? 14 : 17,
                    fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
                    color: muted ? NafarColors.textMuted : NafarColors.text,
                  )),
            ),
            Text(at(t),
                style: TextStyle(
                  fontSize: muted ? 14 : 17,
                  fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
                  color: muted ? NafarColors.textMuted : NafarBrand.emerald,
                  fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                )),
          ]),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.learnTimesTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          DropdownButtonFormField<String>(
            key: const Key('prayer-city'),
            initialValue: city.id,
            decoration: InputDecoration(labelText: l10n.learnTimesCity, prefixIcon: const Icon(Icons.place_outlined)),
            items: <DropdownMenuItem<String>>[
              for (final c in prayerCities) DropdownMenuItem<String>(value: c.id, child: Text(c.name)),
            ],
            onChanged: (id) => ref.read(prayerCityProvider.notifier).select(prayerCityById(id)),
          ),
          const SizedBox(height: NafarSpacing.lg),
          Container(
            key: const Key('prayer-next'),
            padding: const EdgeInsets.all(NafarSpacing.xl),
            decoration: BoxDecoration(
              color: NafarBrand.emerald,
              borderRadius: BorderRadius.circular(NafarRadius.hero),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(l10n.learnTimesSubtitle, style: const TextStyle(color: NafarBrand.goldLight)),
              const SizedBox(height: NafarSpacing.sm),
              Text(
                next == null ? prayerName(context, Prayer.subh) : prayerName(context, next),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: NafarBrand.ivory),
              ),
              const SizedBox(height: NafarSpacing.xs),
              Text(
                next == null
                    ? l10n.learnTimesDone(at(s.tomorrow.times[Prayer.subh]!))
                    : '${at(s.today.times[next]!)} · ${delayText(context, s.untilNext!)}',
                style: const TextStyle(color: NafarBrand.ivory, fontSize: 16),
              ),
            ]),
          ),
          const SizedBox(height: NafarSpacing.lg),
          row(prayerName(context, Prayer.subh), s.today.times[Prayer.subh]!,
              highlight: next == Prayer.subh, key: const Key('prayer-subh')),
          row(l10n.learnTimesSunrise, s.today.sunrise, muted: true),
          for (final p in Prayer.values.skip(1))
            row(prayerName(context, p), s.today.times[p]!, highlight: next == p, key: Key('prayer-${p.name}')),
          LearnHeading(l10n.learnTimesWhen),
          for (final (p, window) in <(Prayer, String)>[
            (Prayer.subh, l10n.learnWhenSubh),
            (Prayer.dhuhr, l10n.learnWhenDhuhr),
            (Prayer.asr, l10n.learnWhenAsr),
            (Prayer.maghrib, l10n.learnWhenMaghrib),
            (Prayer.isha, l10n.learnWhenIsha),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: NafarSpacing.md),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                SizedBox(
                  width: 96,
                  child: Text(prayerName(context, p), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                Expanded(child: Text(window, style: const TextStyle(color: NafarColors.textMuted, height: 1.45))),
              ]),
            ),
          const SizedBox(height: NafarSpacing.md),
          LearnNote(l10n.learnTimesMethod),
        ],
      ),
    );
  }
}
