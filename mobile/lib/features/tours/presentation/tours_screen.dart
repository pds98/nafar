import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/tours.dart';
import '../../../core/router/open_page.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../watch/presentation/watch_widgets.dart';
import '../data/tours_repository.dart';
import 'tour_map.dart';

/// Tours: the towns and daaras the team visited to discover voices, on a map of Senegal.
class ToursScreen extends ConsumerStatefulWidget {
  const ToursScreen({super.key});

  @override
  ConsumerState<ToursScreen> createState() => _ToursScreenState();
}

class _ToursScreenState extends ConsumerState<ToursScreen> {
  int _tour = 0;
  String? _stop;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final async = ref.watch(toursProvider);
    final tours = async.valueOrNull ?? const <Tour>[];
    final tour = tours.isEmpty ? null : tours[_tour.clamp(0, tours.length - 1)];
    final onMap = tour?.stops.where(TourMap.inside).toList() ?? const <TourStop>[];
    final abroad = tour?.stops.where((s) => !TourMap.inside(s)).toList() ?? const <TourStop>[];
    final selected = tour?.stops.where((s) => s.id == _stop).firstOrNull ??
        (onMap.isNotEmpty ? onMap.lastWhere((s) => s.done, orElse: () => onMap.first) : null);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.toursTitle)),
      body: async.isLoading && tours.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : tour == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(NafarSpacing.xl),
                    child: Text(l10n.toursEmpty, key: const Key('tours-empty'), textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.xxl),
                  children: <Widget>[
                    if (tours.length > 1)
                      Wrap(spacing: NafarSpacing.sm, children: <Widget>[
                        for (var i = 0; i < tours.length; i++)
                          ChoiceChip(
                            label: Text(tours[i].title),
                            selected: i == _tour,
                            onSelected: (_) => setState(() {
                              _tour = i;
                              _stop = null;
                            }),
                          ),
                      ]),
                    Text(tour.title,
                        style: const TextStyle(
                            fontFamily: NafarTypography.displayFamily, fontSize: 28, fontWeight: FontWeight.w600)),
                    Text(l10n.toursHint, style: const TextStyle(color: NafarColors.textMuted)),
                    const SizedBox(height: NafarSpacing.sm),
                    Wrap(spacing: NafarSpacing.sm, children: <Widget>[
                      Chip(label: Text(l10n.tourStops(tour.stops.length))),
                      Chip(key: const Key('tour-voices'), label: Text(l10n.tourVoices(tour.voices))),
                    ]),
                    const SizedBox(height: NafarSpacing.md),
                    Container(
                      padding: const EdgeInsets.all(NafarSpacing.md),
                      decoration: BoxDecoration(
                          color: NafarColors.surface,
                          borderRadius: BorderRadius.circular(NafarRadius.card),
                          border: Border.all(color: NafarColors.border)),
                      child: TourMap(
                        key: ValueKey<String>('map-${tour.id}'),
                        stops: onMap,
                        selected: selected?.id,
                        onSelect: (s) => setState(() => _stop = s.id),
                      ),
                    ),
                    const SizedBox(height: NafarSpacing.sm),
                    _StopChips(stops: onMap, selected: selected?.id, onSelect: (s) => setState(() => _stop = s.id)),
                    if (abroad.isNotEmpty) ...<Widget>[
                      const SizedBox(height: NafarSpacing.sm),
                      Text(l10n.tourAbroad, style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: NafarSpacing.xs),
                      _StopChips(stops: abroad, selected: selected?.id, onSelect: (s) => setState(() => _stop = s.id)),
                    ],
                    if (selected != null) _StopCard(stop: selected),
                    if (tour.description.isNotEmpty) ...<Widget>[
                      const SizedBox(height: NafarSpacing.lg),
                      Text(tour.description, style: const TextStyle(color: NafarColors.textMuted, height: 1.45)),
                    ],
                  ],
                ),
    );
  }
}

class _StopChips extends StatelessWidget {
  const _StopChips({required this.stops, required this.selected, required this.onSelect});

  final List<TourStop> stops;
  final String? selected;
  final ValueChanged<TourStop> onSelect;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: <Widget>[
          for (final s in stops)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: NafarSpacing.xs),
              child: ChoiceChip(
                key: Key('tour-stop-${s.id}'),
                label: Text('${s.position}. ${s.city}'),
                selected: s.id == selected,
                onSelected: (_) => onSelect(s),
              ),
            ),
        ]),
      );
}

class _StopCard extends StatelessWidget {
  const _StopCard({required this.stop});

  final TourStop stop;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = stop;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final when = s.visitedOn == null || !s.done
        ? l10n.tourStopUpcoming
        : MaterialLocalizations.of(context).formatMediumDate(s.visitedOn!);
    return AnimatedSwitcher(
      duration: NafarMotion.of(context, NafarMotion.fade),
      child: Container(
        key: ValueKey<String>('stop-card-${s.id}-$locale'),
        width: double.infinity,
        margin: const EdgeInsets.only(top: NafarSpacing.md),
        padding: const EdgeInsets.all(NafarSpacing.lg),
        decoration: BoxDecoration(
          gradient: recitalGradient,
          borderRadius: BorderRadius.circular(NafarRadius.card),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text('${s.position}. ${s.city}${s.region.isNotEmpty && s.region != s.city ? ' · ${s.region}' : ''}',
              key: const Key('tour-stop-title'),
              style: const TextStyle(color: NafarBrand.ivory, fontSize: 18, fontWeight: FontWeight.w800)),
          Text('$when · ${l10n.tourVoices(s.talentsFound)}',
              style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12.5)),
          if (s.summary.isNotEmpty) ...<Widget>[
            const SizedBox(height: NafarSpacing.sm),
            Text(s.summary, style: const TextStyle(color: NafarBrand.ivory, height: 1.45)),
          ],
          if (s.talents.isNotEmpty) ...<Widget>[
            const SizedBox(height: NafarSpacing.md),
            Text(l10n.tourStopTalents, style: const TextStyle(color: NafarBrand.gold, fontWeight: FontWeight.w800)),
            const SizedBox(height: NafarSpacing.xs),
            Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.sm, children: <Widget>[
              for (final t in s.talents)
                ActionChip(
                  key: Key('tour-talent-${t.userId}'),
                  avatar: InitialsAvatar(t.displayName, size: 24, ring: false),
                  label: Text(t.displayName),
                  onPressed: () => context.push(Routes.watchCreator(t.userId)),
                ),
            ]),
          ],
          const SizedBox(height: NafarSpacing.sm),
          Text(l10n.tourStopNoNames, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12)),
          if (s.eventId != null) ...<Widget>[
            const SizedBox(height: NafarSpacing.sm),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
              onPressed: () => context.openPage(Routes.event(s.eventId!)),
              child: Text(l10n.tourStopEvent),
            ),
          ],
        ]),
      ),
    );
  }
}
