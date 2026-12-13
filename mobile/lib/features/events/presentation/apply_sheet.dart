import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/idempotency.dart';
import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/application.dart';
import '../../../core/models/event.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../my_applications/data/applications_repository.dart';
import '../data/events_repository.dart';

/// The three choices of the prototype's seat-request sheet. `site` and
/// `center` are both `physical` for the API; `remote` sends only the mode.
enum SeatRequestMode { site, center, remote }

/// "Demander une place" bottom sheet (prototype: modes site / centre /
/// à distance, family size 1–6, accessibility switch, 48 h confirmation and
/// waiting-list explainer).
class ApplySheet extends ConsumerStatefulWidget {
  const ApplySheet({super.key, required this.event, required this.initialMode});

  final NafarEvent event;
  final SeatRequestMode initialMode;

  @override
  ConsumerState<ApplySheet> createState() => _ApplySheetState();
}

class _ApplySheetState extends ConsumerState<ApplySheet> {
  late SeatRequestMode _mode;
  EventVenue? _venue;
  int _partySize = 1;
  bool _accessibility = false;
  final _accessibilityDetails = TextEditingController();
  bool _busy = false;

  /// One key per user intent; reused if the user retries after a failure.
  /// Regenerated only when the request content changes.
  String _idempotencyKey = IdempotencyKeys.generate();

  List<EventVenue> _venuesFor(SeatRequestMode m) => switch (m) {
        SeatRequestMode.site => widget.event.bookableVenues
            .where((v) => !v.venue.isCommunityCenter)
            .toList(),
        SeatRequestMode.center => widget.event.bookableVenues
            .where((v) => v.venue.isCommunityCenter)
            .toList(),
        SeatRequestMode.remote => const <EventVenue>[],
      };

  bool _modeAvailable(SeatRequestMode m) => m == SeatRequestMode.remote
      ? widget.event.remoteParticipationEnabled
      : _venuesFor(m).isNotEmpty;

  int get _maxParty {
    final m = widget.event.maxPartySize;
    return m < 1 ? 1 : (m > 6 ? 6 : m);
  }

  @override
  void initState() {
    super.initState();
    _mode = _modeAvailable(widget.initialMode)
        ? widget.initialMode
        : SeatRequestMode.values.firstWhere(
            _modeAvailable,
            orElse: () => SeatRequestMode.remote,
          );
    final venues = _venuesFor(_mode);
    _venue = venues.isEmpty ? null : venues.first;
  }

  void _changed(VoidCallback fn) {
    setState(() {
      fn();
      _idempotencyKey = IdempotencyKeys.generate();
    });
  }

  void _selectMode(SeatRequestMode m) => _changed(() {
        _mode = m;
        final venues = _venuesFor(m);
        _venue = venues.isEmpty ? null : venues.first;
      });

  @override
  void dispose() {
    _accessibilityDetails.dispose();
    super.dispose();
  }

  ApplicationRequest _request() {
    if (_mode == SeatRequestMode.remote) {
      return const ApplicationRequest(mode: ParticipationMode.remote);
    }
    final details = _accessibilityDetails.text.trim();
    return ApplicationRequest(
      mode: ParticipationMode.physical,
      eventVenueId: _venue?.eventVenueId,
      partySize: _partySize,
      // category_code omitted: defaults server-side to "general".
      accessibilityNeeds: _accessibility
          ? (details.isEmpty ? context.l10n.accessibilitySwitch : details)
          : null,
    );
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(eventsRepositoryProvider)
          .apply(widget.event.id, _request(), idempotencyKey: _idempotencyKey);
      ref.invalidate(myApplicationsProvider);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final msg = context.l10n.applicationSubmitted;
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(msg)));
    } on Exception catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _session(EventSession? s) => s == null
      ? ''
      : ' · ${s.label}, ${Fmt.shortDateTime(context, s.startsAt)}';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final event = widget.event;
    final isPhysical = _mode != SeatRequestMode.remote;
    final venues = _venuesFor(_mode);

    final modes = <(SeatRequestMode, String, String)>[
      (SeatRequestMode.site, l10n.seatModeSite, l10n.seatModeSiteHint),
      (SeatRequestMode.center, l10n.seatModeCenter, l10n.seatModeCenterHint),
      (SeatRequestMode.remote, l10n.seatModeRemote, l10n.seatModeRemoteHint),
    ];

    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: NafarSpacing.gutter,
        end: NafarSpacing.gutter,
        bottom: MediaQuery.viewInsetsOf(context).bottom + NafarSpacing.xl,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(l10n.seatRequestTitle, style: theme.textTheme.headlineSmall),
            const SizedBox(height: NafarSpacing.xs),
            Text(
              event.title,
              style: const TextStyle(color: NafarColors.textMuted),
            ),
            const SizedBox(height: NafarSpacing.lg),

            // ---- Mode (radio group) ----
            Semantics(
              label: l10n.modeLabel,
              container: true,
              child: Column(
                children: <Widget>[
                  for (final (m, title, hint) in modes)
                    RadioListTile<SeatRequestMode>(
                      key: Key('seat-mode-${m.name}'),
                      value: m,
                      groupValue: _mode,
                      onChanged: _modeAvailable(m) && !_busy
                          ? (v) => _selectMode(v!)
                          : null,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(hint),
                    ),
                ],
              ),
            ),

            // ---- Venue (site / centre) ----
            if (isPhysical && venues.length > 1) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              for (final v in venues)
                RadioListTile<String>(
                  value: v.eventVenueId,
                  groupValue: _venue?.eventVenueId,
                  onChanged: (id) => _changed(
                    () =>
                        _venue = venues.firstWhere((x) => x.eventVenueId == id),
                  ),
                  contentPadding: EdgeInsets.zero,
                  title: Text(v.venue.name),
                  subtitle: Text(
                    '${v.venue.city} · ${v.venue.region}'
                    '${_session(widget.event.sessionOf(v))}',
                  ),
                ),
            ] else if (isPhysical && _venue != null) ...<Widget>[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.place_outlined,
                  color: NafarColors.primary,
                ),
                title: Text(_venue!.venue.name),
                subtitle: Text(
                  '${_venue!.venue.city} · ${_venue!.venue.region}'
                  '${_session(widget.event.sessionOf(_venue!))}',
                ),
              ),
            ],

            // ---- Family size + accessibility (not for remote) ----
            if (isPhysical) ...<Widget>[
              const Divider(),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          l10n.familySizeLabel,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          l10n.familySizeHint(_maxParty),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton.outlined(
                    tooltip: '−1',
                    icon: const Icon(Icons.remove),
                    onPressed: _partySize > 1
                        ? () => _changed(() => _partySize--)
                        : null,
                  ),
                  SizedBox(
                    width: 36,
                    child: Text(
                      '$_partySize',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                      semanticsLabel: l10n.partySizeValue(_partySize),
                    ),
                  ),
                  IconButton.outlined(
                    tooltip: '+1',
                    icon: const Icon(Icons.add),
                    onPressed: _partySize < _maxParty
                        ? () => _changed(() => _partySize++)
                        : null,
                  ),
                ],
              ),
              SwitchListTile.adaptive(
                key: const Key('accessibility-switch'),
                contentPadding: EdgeInsets.zero,
                value: _accessibility,
                onChanged: (v) => _changed(() => _accessibility = v),
                title: Text(
                  l10n.accessibilitySwitch,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(l10n.accessibilitySwitchHint),
              ),
              if (_accessibility)
                TextField(
                  controller: _accessibilityDetails,
                  minLines: 1,
                  maxLines: 3,
                  maxLength: 500,
                  onChanged: (_) =>
                      _idempotencyKey = IdempotencyKeys.generate(),
                  decoration: InputDecoration(
                    labelText: l10n.accessibilityLabel,
                    hintText: l10n.accessibilityHint,
                  ),
                ),
            ],

            // ---- How seats are allocated (site lottery) ----
            if (_mode == SeatRequestMode.site) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Container(
                padding: const EdgeInsets.all(NafarSpacing.cardPad),
                decoration: BoxDecoration(
                  color: NafarColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(NafarRadius.control),
                ),
                child: Text(
                  l10n.allocationExplainer(event.confirmationWindowHours),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: NafarColors.text,
                  ),
                ),
              ),
            ],
            const SizedBox(height: NafarSpacing.lg),
            FilledButton(
              onPressed:
                  _busy || (isPhysical && _venue == null) ? null : _submit,
              child: _busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      isPhysical ? l10n.submitSeatRequest : l10n.submitRemote,
                    ),
            ),
            const SizedBox(height: NafarSpacing.sm),
            Text(
              l10n.assistedHint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
