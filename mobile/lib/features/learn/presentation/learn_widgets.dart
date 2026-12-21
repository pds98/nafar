import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../data/learn_content.dart';
import '../data/prayer_times.dart';

/// Language code of the guides (fr, en, ar, wo).
String learnLang(BuildContext context) => Localizations.localeOf(context).languageCode;

IconData learnIcon(String id) => switch (id) {
      LearnIds.pillars => Icons.account_balance_outlined,
      LearnIds.faith => Icons.favorite_outline,
      LearnIds.wudu => Icons.water_drop_outlined,
      LearnIds.salat => Icons.mosque_outlined,
      LearnIds.farata => Icons.checklist_rtl,
      LearnIds.duas => Icons.menu_book_outlined,
      LearnIds.times => Icons.schedule,
      'qibla' => Icons.explore,
      LearnIds.makkah => Icons.explore_outlined,
      LearnIds.waxtaan => Icons.record_voice_over_outlined,
      LearnIds.assistant => Icons.mic_none,
      'quran' => Icons.auto_stories_outlined,
      'academy' => Icons.menu_book_outlined,
      'feed' => Icons.play_circle_outline,
      'live' => Icons.podcasts_outlined,
      'events' => Icons.event_outlined,
      'community' => Icons.groups_outlined,
      'impact' => Icons.volunteer_activism_outlined,
      'talents' => Icons.mic_external_on_outlined,
      _ => Icons.circle_outlined,
    };

/// A place of the app the guides or the assistant can open: its name and how to go there.
({String label, void Function(BuildContext) open})? learnPlace(BuildContext context, String id) {
  final l10n = context.l10n;
  final topic = learnTopic(learnLang(context), id);
  if (topic != null) return (label: topic.title, open: (c) => c.push(Routes.learnTopic(id)));
  return switch (id) {
    LearnIds.times => (label: l10n.learnTimesTitle, open: (c) => c.push(Routes.learnTimes)),
    LearnIds.waxtaan => (label: l10n.learnWaxtaanTitle, open: (c) => c.push(Routes.learnWaxtaan)),
    'quran' => (label: l10n.mushafOpen, open: (c) => c.push(Routes.mushaf)),
    'academy' => (label: l10n.academyTitle, open: (c) => c.go(Routes.quran)),
    'feed' => (label: l10n.navHome, open: (c) => c.go(Routes.feed)),
    'live' => (label: l10n.navLive, open: (c) => c.go(Routes.live)),
    'events' => (label: l10n.navEvents, open: (c) => c.go(Routes.events)),
    'community' => (label: l10n.navDiscover, open: (c) => c.go(Routes.discover)),
    'impact' => (label: l10n.impactTitle, open: (c) => c.go(Routes.impact)),
    'talents' => (label: l10n.talentsTitle, open: (c) => c.go(Routes.talents)),
    _ => null,
  };
}

String prayerName(BuildContext context, Prayer p) {
  final l10n = context.l10n;
  return switch (p) {
    Prayer.subh => l10n.prayerSubh,
    Prayer.dhuhr => l10n.prayerDhuhr,
    Prayer.asr => l10n.prayerAsr,
    Prayer.maghrib => l10n.prayerMaghrib,
    Prayer.isha => l10n.prayerIsha,
  };
}

String hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String delayText(BuildContext context, Duration d) {
  final mins = (d.inSeconds / 60).ceil();
  final h = mins ~/ 60, m = mins % 60;
  return h > 0 ? context.l10n.learnDelayHm(h, m) : context.l10n.learnDelayM(m);
}

/// One clean row of the menu: icon in a soft square, title, one line, chevron.
class LearnTile extends StatelessWidget {
  const LearnTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
      child: Material(
        color: NafarColors.surface,
        borderRadius: BorderRadius.circular(NafarRadius.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(NafarRadius.card),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.lg, vertical: NafarSpacing.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(NafarRadius.card),
              border: Border.all(color: NafarColors.border),
            ),
            child: Row(children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: NafarBrand.sage,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: NafarBrand.emerald),
              ),
              const SizedBox(width: NafarSpacing.lg),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(title, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: const TextStyle(color: NafarColors.textMuted, fontSize: 13.5)),
                ]),
              ),
              const SizedBox(width: NafarSpacing.sm),
              trailing ?? const Icon(Icons.chevron_right, color: NafarColors.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A soft note (sage background), for "ask your imam" and sources.
class LearnNote extends StatelessWidget {
  const LearnNote(this.text, {super.key, this.icon = Icons.info_outline});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        decoration: BoxDecoration(
          color: NafarBrand.sage.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(NafarRadius.card),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Icon(icon, size: 20, color: NafarBrand.emerald),
          const SizedBox(width: NafarSpacing.md),
          Expanded(child: Text(text, style: const TextStyle(height: 1.45))),
        ]),
      );
}

/// Section title of the menu and the guides.
class LearnHeading extends StatelessWidget {
  const LearnHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: NafarSpacing.xl, bottom: NafarSpacing.md),
        child: Text(text,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: NafarBrand.emerald)),
      );
}
