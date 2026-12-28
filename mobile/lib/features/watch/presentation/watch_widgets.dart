import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import 'quick_profile.dart';

String riwayaLabel(String r) => r == 'warsh' ? 'Warsh' : 'Hafs';

/// Nafar Watch error codes first, then the app-wide messages.
String watchError(BuildContext context, Object error) {
  final l10n = context.l10n;
  final raw = '$error'; // what the browser or the phone says about the camera and microphone
  if (raw.contains('getUserMedia')) {
    return raw.contains('NotAllowed') || raw.contains('ermission') ? l10n.liveDeviceRefused : l10n.liveDeviceMissing;
  }
  return switch (ApiException.from(error).code) {
    'entries_closed' => l10n.watchErrEntriesClosed,
    'followers_only' => l10n.watchErrFollowersOnly,
    'chat_paused' => l10n.recitalChatPaused,
    'slow_mode' => l10n.watchErrSlowMode,
    'blocked_word' => l10n.watchErrBlockedWord,
    'requests_closed' => l10n.watchErrRequestsClosed,
    'stage_full' => l10n.watchErrStageFull,
    'capacity_below_seated' => l10n.watchErrCapacity,
    'too_many_recitals' || 'too_many_pending' => l10n.watchErrTooMany,
    'connect_profile_required' || 'rules_outdated' => l10n.watchErrProfile,
    'recital_not_found' => l10n.watchErrNotFound,
    'already_asked' => l10n.recitalAskSent,
    'contest_needs_two' => l10n.contestErrTwo,
    'contest_full' => l10n.contestErrFull,
    'contest_member_unavailable' => l10n.contestErrMember,
    'contest_not_on_stage' => l10n.contestErrStage,
    'contest_adults_only' => l10n.contestErrAdults,
    'invalid_step' => l10n.contestErrMoved,
    'not_live' => l10n.contestErrLive,
    'bad_reference' => l10n.watchErrReference,
    'too_large' => l10n.watchErrTooLarge,
    'quota_exceeded' => l10n.watchErrQuota,
    'server_full' => l10n.watchErrServerFull,
    _ => errorMessage(context, error),
  };
}

/// Writing, speaking or publishing asks once for a name and the 18+ declaration: a small sheet, on
/// the spot.
bool needsProfile(Object? error) {
  if (error == null) return false;
  final code = ApiException.from(error).code;
  return code == 'connect_profile_required' || code == 'rules_outdated';
}

/// An error line; when the person has not given their name yet, a button to do it right here.
class WatchErrorText extends StatefulWidget {
  const WatchErrorText(this.error, {super.key, this.onDark = false});

  final Object error;
  final bool onDark;

  @override
  State<WatchErrorText> createState() => _WatchErrorTextState();
}

class _WatchErrorTextState extends State<WatchErrorText> {
  bool _done = false;

  @override
  void didUpdateWidget(WatchErrorText old) {
    super.didUpdateWidget(old);
    if (old.error != widget.error) _done = false;
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NafarSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(watchError(context, widget.error),
              key: const Key('watch-error'),
              style: TextStyle(color: widget.onDark ? NafarBrand.goldLight : NafarColors.danger)),
          if (needsProfile(widget.error))
            TextButton(
              key: const Key('watch-join-community'),
              onPressed: () async {
                final ok = await showQuickProfile(context);
                if (ok && mounted) setState(() => _done = true);
              },
              child: Text(context.l10n.watchJoinCommunity),
            ),
        ],
      ),
    );
  }
}

/// A round avatar with initials. No photo: faces are never needed.
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar(this.name, {super.key, this.size = 44, this.ring = true});

  final String name;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: NafarBrand.emerald,
          border: ring ? Border.all(color: NafarBrand.gold, width: 2) : null,
        ),
        child: Text(initialsOf(name),
            style: TextStyle(
                fontFamily: NafarTypography.displayFamily,
                fontWeight: FontWeight.w700,
                fontSize: size * 0.42,
                color: NafarBrand.ivory)),
      );
}

class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(color: NafarStatusColors.live, borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          Container(
              width: 6, height: 6, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label ?? context.l10n.watchLiveBadge,
              style: const TextStyle(
                  color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
        ]),
      );
}

/// A soft chip on dark backgrounds.
class GlassChip extends StatelessWidget {
  const GlassChip(this.label, {super.key, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: const Color(0x29FAF8F1), borderRadius: BorderRadius.circular(NafarRadius.chip)),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          if (icon != null) ...<Widget>[Icon(icon, size: 14, color: NafarBrand.ivory), const SizedBox(width: 4)],
          Text(label, style: const TextStyle(color: NafarBrand.ivory, fontSize: 12, fontWeight: FontWeight.w700)),
        ]),
      );
}

/// How full a recital is. Hidden during a recitation (no counter).
class PlacesBar extends StatelessWidget {
  const PlacesBar(this.recital, {super.key, this.onDark = true});

  final Recital recital;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fill = recital.fill;
    final muted = onDark ? NafarColors.onStageMuted : NafarColors.textMuted;
    if (fill == null) {
      return Text(l10n.recitalCounterHidden, style: TextStyle(color: muted, fontSize: 12));
    }
    final full = recital.seatsTaken! >= recital.capacity;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      Row(children: <Widget>[
        Text(l10n.recitalPlaces(recital.seatsTaken!, recital.capacity),
            style: TextStyle(color: onDark ? NafarBrand.ivory : NafarColors.text, fontSize: 12.5,
                fontWeight: FontWeight.w700)),
        const Spacer(),
        if (full)
          Text(l10n.recitalFull,
              style: const TextStyle(color: NafarStatusColors.live, fontSize: 12, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: fill.clamp(0, 1).toDouble(),
          minHeight: 6,
          color: full ? NafarStatusColors.live : NafarBrand.gold,
          backgroundColor: onDark ? const Color(0x33FAF8F1) : NafarBrand.sage,
        ),
      ),
    ]);
  }
}

String audienceLabel(BuildContext context, RecitalAudience a) => switch (a) {
      RecitalAudience.public => context.l10n.audiencePublic,
      RecitalAudience.followers => context.l10n.audienceFollowers,
      RecitalAudience.invite => context.l10n.audienceInvite,
    };

/// Background of a recital without a picture: the brand's night green.
const recitalGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: <Color>[Color(0xFF0A4A3F), Color(0xFF073B32), Color(0xFF081A24)],
);

/// Straight back to Accueil from a full-screen page that has no bottom bar.
class HomeButton extends StatelessWidget {
  const HomeButton({super.key = const Key('go-home')});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: context.l10n.navHome,
        icon: const Icon(Icons.home_outlined),
        onPressed: () => context.go(Routes.home),
      );
}
