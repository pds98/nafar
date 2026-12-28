import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:url_launcher/url_launcher.dart';

import 'parcours.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../application/learn_controllers.dart';
import '../data/learn_content.dart';
import 'assisted.dart';
import 'learn_widgets.dart';

/// "Apprendre l'islam": one clean menu. A picture, the next prayer, then the guides, then
/// the talks and the assistant. Nothing else on the page.
class LearnScreen extends ConsumerStatefulWidget {
  const LearnScreen({super.key});

  @override
  ConsumerState<LearnScreen> createState() => _LearnScreenState();
}

class _LearnScreenState extends ConsumerState<LearnScreen> {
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
    final topics = learnTopics(learnLang(context));
    LearnTopic topic(String id) => topics.firstWhere((t) => t.id == id);
    Widget guide(String id) {
      final t = topic(id);
      return LearnTile(
        key: Key('learn-$id'),
        icon: learnIcon(id),
        title: t.title,
        subtitle: t.subtitle,
        onTap: () => context.push(Routes.learnTopic(id)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.learnTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          NafarSpacing.gutter,
          NafarSpacing.sm,
          NafarSpacing.gutter,
          NafarSpacing.xxxl,
        ),
        children: <Widget>[
          const _Hero(),
          const SizedBox(height: NafarSpacing.md),
          const _NextPrayer(),
          LearnTile(
            icon: Icons.auto_stories_outlined,
            title: 'Mon parcours',
            subtitle: 'Coach coranique · programme quotidien',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Parcours())),
          ),
          LearnTile(
            key: const Key('learn-qibla'),
            icon: learnIcon('qibla'),
            title: l10n.qiblaTitle,
            subtitle: l10n.qiblaMenuHint,
            onTap: () => context.push(Routes.learnQibla),
          ),
          LearnHeading(l10n.learnMenuGuides),
          guide(LearnIds.pillars),
          guide(LearnIds.wudu),
          guide(LearnIds.salat),
          LearnTile(
            icon: Icons.accessibility_new,
            title: 'Prière assistée',
            subtitle: 'Observer, écouter et refaire les gestes',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Assisted())),
          ),
          if (kIsWeb)
            LearnTile(
              icon: Icons.videocam_outlined,
              title: 'Atelier de posture',
              subtitle: 'Caméra facultative · analyse sur cet appareil',
              onTap: () async {
                final ok = await launchUrl(Uri.base.resolve('/posture.html'), webOnlyWindowName: '_blank');
                if (!ok && context.mounted)
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Autorise l’ouverture de la page.')));
              },
            ),
          guide(LearnIds.duas),
          LearnTile(
            key: const Key('learn-dhikr'),
            icon: Icons.radio_button_checked,
            title: l10n.dhikrTitle,
            subtitle: l10n.dhikrSubtitle,
            onTap: () => context.push(Routes.dhikr),
          ),
          LearnTile(
            key: const Key('learn-khatm'),
            icon: Icons.menu_book,
            title: l10n.khatmTitle,
            subtitle: l10n.khatmSubtitle,
            onTap: () => context.push(Routes.khatm),
          ),
          LearnTile(
            key: const Key('learn-prayers'),
            icon: Icons.groups_outlined,
            title: l10n.pgTitle,
            subtitle: l10n.pgSubtitle,
            onTap: () => context.push(Routes.prayers),
          ),
          guide(LearnIds.farata),
          guide(LearnIds.faith),
          guide(LearnIds.makkah),
          LearnHeading(l10n.learnMenuMore),
          LearnTile(
            key: const Key('learn-waxtaan'),
            icon: learnIcon(LearnIds.waxtaan),
            title: l10n.learnWaxtaanTitle,
            subtitle: l10n.learnWaxtaanSubtitle,
            onTap: () => context.push(Routes.learnWaxtaan),
          ),
          LearnTile(
            key: const Key('learn-assistant'),
            icon: learnIcon(LearnIds.assistant),
            title: l10n.learnAssistantTitle,
            subtitle: l10n.learnAssistantSubtitle,
            onTap: () => context.push(Routes.learnAsk),
          ),
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.learnSchoolNote, style: const TextStyle(color: NafarColors.textMuted, fontSize: 13)),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ClipRRect(
      borderRadius: BorderRadius.circular(NafarRadius.hero),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Image.asset(
              'assets/images/learn/hero.webp',
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const ColoredBox(color: NafarBrand.emerald),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[Color(0x00073B32), Color(0xE6073B32)],
                  stops: <double>[0.35, 1],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(NafarSpacing.lg),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    l10n.learnTitle,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: NafarBrand.ivory),
                  ),
                  const SizedBox(height: NafarSpacing.xs),
                  Text(l10n.learnSubtitle, style: const TextStyle(color: NafarBrand.ivory)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The next prayer at a glance; opens the day's times.
class _NextPrayer extends ConsumerWidget {
  const _NextPrayer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final city = ref.watch(prayerCityProvider);
    final s = prayerSchedule(city, ref.watch(clockProvider)());
    final next = s.next;
    final title = next == null
        ? l10n.learnTimesDone(hhmm(city.local(s.tomorrow.times.values.first)))
        : l10n.learnTimesNext(prayerName(context, next), delayText(context, s.untilNext!));
    return LearnTile(
      key: const Key('learn-times'),
      icon: learnIcon(LearnIds.times),
      title: title,
      subtitle: next == null ? city.name : '${hhmm(city.local(s.today.times[next]!))} · ${city.name}',
      onTap: () => context.push(Routes.learnTimes),
    );
  }
}
