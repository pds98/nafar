import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/event.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../events/data/events_repository.dart';

/// A place the person can search around, without sharing their position.
class NearbyPlace {
  const NearbyPlace(this.name, this.lat, this.lon);

  final String name;
  final double lat;
  final double lon;
}

/// Cities offered in the "Centres près de moi" picker. Choosing a city sends
/// only that city's centre point: no device location, no permission prompt.
/// (Device location can be added once the app ships with platform folders,
/// behind an explicit opt-in.)
const List<NearbyPlace> nearbyPlaces = <NearbyPlace>[
  NearbyPlace('Dakar', 14.69, -17.45),
  NearbyPlace('Pikine', 14.75, -17.39),
  NearbyPlace('Rufisque', 14.72, -17.27),
  NearbyPlace('Thiès', 14.79, -16.93),
  NearbyPlace('Mbour', 14.42, -16.96),
  NearbyPlace('Touba', 14.85, -15.88),
  NearbyPlace('Kaolack', 14.15, -16.07),
  NearbyPlace('Saint-Louis', 16.03, -16.49),
  NearbyPlace('Ziguinchor', 12.56, -16.27),
  NearbyPlace('Tambacounda', 13.77, -13.67),
  NearbyPlace('Paris', 48.86, 2.35),
  NearbyPlace('Montréal', 45.50, -73.57),
];

final nearbyVenuesProvider =
    FutureProvider.autoDispose.family<List<NearbyVenue>, NearbyPlace>(
  (ref, place) =>
      ref.watch(eventsRepositoryProvider).nearbyVenues(place.lat, place.lon),
);

/// "Centres près de moi": approved broadcast centres and venues around a
/// chosen city, nearest first, with their distance.
class NearbyCentres extends ConsumerStatefulWidget {
  const NearbyCentres({super.key});

  @override
  ConsumerState<NearbyCentres> createState() => _NearbyCentresState();
}

class _NearbyCentresState extends ConsumerState<NearbyCentres> {
  NearbyPlace? _place;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final place = _place;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(l10n.nearbyTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: NafarSpacing.xs),
        Text(
          l10n.nearbyIntro,
          style: const TextStyle(color: NafarColors.textMuted),
        ),
        const SizedBox(height: NafarSpacing.sm),
        Wrap(
          spacing: NafarSpacing.sm,
          runSpacing: NafarSpacing.xs,
          children: <Widget>[
            for (final p in nearbyPlaces)
              ChoiceChip(
                key: Key('nearby-${p.name}'),
                label: Text(p.name),
                selected: place == p,
                onSelected: (_) => setState(() => _place = p),
              ),
          ],
        ),
        const SizedBox(height: NafarSpacing.md),
        if (place != null)
          ref.watch(nearbyVenuesProvider(place)).when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(NafarSpacing.md),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => ErrorView(
                  error: e,
                  onRetry: () => ref.invalidate(nearbyVenuesProvider(place)),
                ),
                data: (venues) => venues.isEmpty
                    ? Text(
                        l10n.nearbyNone(place.name),
                        style: const TextStyle(color: NafarColors.textMuted),
                      )
                    : Column(
                        children: <Widget>[
                          for (final n in venues)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(
                                Icons.place_outlined,
                                color: NafarColors.primary,
                              ),
                              title: Text(n.venue.name),
                              subtitle: Text(
                                '${n.venue.city} · ${n.venue.region}',
                              ),
                              trailing: Text(
                                l10n.distanceKm(
                                  n.distanceKm.toStringAsFixed(1),
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
      ],
    );
  }
}
