import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/simulated_badge.dart';

/// Remote participation — PLACEHOLDER, rendered with the published `live`
/// palette.
///
/// Streaming is NOT connected in this MVP. Product rules applied here:
/// * no comments, likes, reactions, viewer counts or rankings during a
///   recitation (likes only exist on replays / documentaries / rooms outside
///   recitation — see Discover);
/// * "Allumer ma lumière" is SILENT: no animation, no counter, no
///   notification; it only changes this user's own label;
/// * no Quranic text is generated or hard-coded; recitation content must come
///   from a validated source.
class LiveScreen extends StatelessWidget {
  const LiveScreen({super.key, this.eventId});

  final String? eventId;

  @override
  Widget build(BuildContext context) => Theme(
        data: AppTheme.live(),
        child: _LiveBody(eventId: eventId),
      );
}

class _LiveBody extends StatefulWidget {
  const _LiveBody({this.eventId});

  final String? eventId;

  @override
  State<_LiveBody> createState() => _LiveBodyState();
}

class _LiveBodyState extends State<_LiveBody> {
  bool _audioOnly = true; // low-bandwidth by default
  bool _lit = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const p = NafarPalette.live;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        foregroundColor: p.ink,
        title: Text(l10n.liveTitle),
        actions: const <Widget>[
          Padding(
            padding: EdgeInsetsDirectional.only(end: NafarSpacing.lg),
            child: Center(child: SimulatedBadge()),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(NafarSpacing.gutter),
          children: <Widget>[
            // Unmissable simulation banner.
            Semantics(
              container: true,
              liveRegion: true,
              child: Container(
                key: const Key('live-simulation-banner'),
                padding: const EdgeInsets.all(NafarSpacing.md),
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border.all(color: NafarBrand.goldLight, width: 2),
                  borderRadius: BorderRadius.circular(NafarRadius.control),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.science_outlined,
                      color: NafarBrand.goldLight,
                    ),
                    const SizedBox(width: NafarSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.liveSimulationBanner,
                        style: const TextStyle(
                          color: NafarBrand.goldLight,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: NafarSpacing.lg),

            // Stage (placeholder player). No animation: recitation time.
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Container(
                key: const Key('live-stage'),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(NafarRadius.card),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(NafarSpacing.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      _audioOnly
                          ? Icons.graphic_eq
                          : Icons.videocam_off_outlined,
                      color: NafarBrand.gold,
                      size: 48,
                    ),
                    const SizedBox(height: NafarSpacing.md),
                    Text(
                      l10n.livePlaceholder,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: p.muted),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: NafarSpacing.lg),

            // Silent light: no animation, no count, no notification.
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                key: const Key('live-light'),
                style: FilledButton.styleFrom(
                  backgroundColor: NafarBrand.gold,
                  foregroundColor: NafarBrand.navy,
                  animationDuration: Duration.zero,
                ),
                icon: Icon(_lit ? Icons.star : Icons.star_border),
                label: Text(_lit ? l10n.liveLightOn : l10n.liveLightOff),
                onPressed: () => setState(() => _lit = !_lit),
              ),
            ),
            const SizedBox(height: NafarSpacing.xs),
            Text(
              l10n.liveLightHint,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: p.muted,
                fontSize: NafarTypography.smallSize,
              ),
            ),
            const SizedBox(height: NafarSpacing.lg),

            SwitchListTile.adaptive(
              key: const Key('audio-only-toggle'),
              contentPadding: EdgeInsets.zero,
              value: _audioOnly,
              onChanged: (v) => setState(() => _audioOnly = v),
              title: Text(l10n.liveAudioOnly),
              subtitle: Text(l10n.liveAudioOnlyHint),
              secondary: const Icon(Icons.headphones_outlined),
            ),
            Divider(color: p.line),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.self_improvement_outlined,
                color: NafarBrand.gold,
              ),
              title: Text(l10n.liveDistractionFree),
            ),
            // Deliberately NO comments, likes, reactions, viewer counts or rankings.
          ],
        ),
      ),
    );
  }
}
