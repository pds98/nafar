import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_exception.dart';
import '../../core/l10n/l10n.dart';
import '../../core/l10n/locale_controller.dart';
import '../../core/models/json.dart';
import '../../core/router/routes.dart';
import '../../core/theme/tokens.dart';
import '../circles/circles_api.dart';
import '../learn/application/learn_controllers.dart';
import '../learn/data/prayer_times.dart';
import '../learn/presentation/learn_widgets.dart' show delayText, prayerName;
import '../watch/presentation/share_invite.dart';
import 'prayer_rows.dart';

const _daily = <String, Prayer>{
  'fajr': Prayer.subh,
  'dhuhr': Prayer.dhuhr,
  'asr': Prayer.asr,
  'maghrib': Prayer.maghrib,
  'isha': Prayer.isha,
};
const _all = <String>['fajr', 'dhuhr', 'asr', 'maghrib', 'isha', 'jumua', 'tarawih', 'eid'];

String groupPrayerName(BuildContext context, String id) => switch (id) {
      'jumua' => context.l10n.pgJumua,
      'tarawih' => context.l10n.pgTarawih,
      'eid' => context.l10n.pgEid,
      _ => prayerName(context, _daily[id] ?? Prayer.subh),
    };

/// "Aujourd'hui 19:05", "Demain 05:50", or the day.
String prayerMoment(BuildContext context, DateTime at) {
  final locale = intlLocaleFor(Localizations.localeOf(context));
  final now = DateTime.now();
  final days = DateTime.utc(at.year, at.month, at.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  final day = switch (days) {
    0 => context.l10n.pgToday,
    1 => context.l10n.pgTomorrow,
    _ => toBeginningOfSentenceCase(DateFormat.MMMEd(locale).format(at)),
  };
  return '$day ${DateFormat.Hm(locale).format(at)}';
}

DateTime _at(Json j) => (jDate(j, 'at') ?? DateTime.now()).toLocal();

Widget _column(Widget child) =>
    Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: child));

double _stage(BuildContext context) => (MediaQuery.sizeOf(context).height * .52).clamp(300.0, 560.0).roundToDouble();

/// The courtyard under the top of the screen, fading into the page.
class _Court extends StatelessWidget {
  const _Court({required this.rows});
  final Widget rows;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: _stage(context),
        child: Stack(fit: StackFit.expand, children: <Widget>[
          SoftSides(image: 'assets/images/courtyard.webp', pictureWidth: 640, child: rows),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    const Color(0x59081A24),
                    const Color(0x00081A24),
                    NafarColors.background.withValues(alpha: 0),
                    NafarColors.background,
                  ],
                  stops: const <double>[0, .25, .9, .985],
                ),
              ),
            ),
          ),
        ]),
      );
}

/// "Prière en groupe": the next meetings, and one button to suggest one.
class PrayersHome extends ConsumerStatefulWidget {
  const PrayersHome({super.key});
  @override
  ConsumerState<PrayersHome> createState() => _PrayersHomeState();
}

class _PrayersHomeState extends ConsumerState<PrayersHome> {
  List<Json>? _list;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final l = await ref.read(circlesApiProvider).list('prayers');
      if (mounted) {
        setState(() {
          _list = l;
          _failed = false;
        });
      }
    } on ApiException {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open(String id) async {
    await context.push(Routes.prayerMeeting(id));
    if (mounted) await _load();
  }

  Future<void> _new() async {
    final d = await showModalBottomSheet<Json>(
        context: context, isScrollControlled: true, showDragHandle: true, useSafeArea: true,
        builder: (_) => const _MeetingSheet());
    if (d == null || !mounted) return;
    final c = await withFirstName(
        context, (me) => ref.read(circlesApiProvider).create('prayers', <String, dynamic>{...d, ...me}));
    if (c != null && mounted) await _open(jString(c, 'id'));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, title: Text(l.pgTitle)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: EdgeInsets.zero, children: <Widget>[
          const _Court(rows: PrayerRows(places: <Place>[
            (name: null, women: false, me: false),
            (name: null, women: false, me: false),
            (name: null, women: false, me: false),
          ])),
          _column(Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              Text(l.pgIntro, textAlign: TextAlign.center, style: text.titleLarge?.copyWith(height: 1.3)),
              const SizedBox(height: 20),
              FilledButton(
                key: const Key('prayer-new'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
                onPressed: _new,
                child: Text(l.pgNew),
              ),
              if (_failed) TextButton(onPressed: _load, child: Text(l.circleError, textAlign: TextAlign.center)),
              const SizedBox(height: 30),
              if (_list != null) Text(l.pgMine, style: text.titleMedium),
              const SizedBox(height: 10),
              if (_list?.isEmpty ?? false) Text(l.pgNone, style: const TextStyle(color: NafarColors.textMuted)),
              for (final m in _list ?? const <Json>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: NafarColors.surface,
                    borderRadius: BorderRadius.circular(NafarRadius.card),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                      title: Text('${groupPrayerName(context, jString(m, 'prayer'))} · ${prayerMoment(context, _at(m))}',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(jString(m, 'phase') == 'open'
                          ? '${jString(m, 'place')}\n${l.pgComing(jInt(m, 'people'))}'
                          : l.pgCancelled),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(jString(m, 'id')),
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              Text(l.pgOnSite, style: const TextStyle(color: NafarColors.textMuted, fontSize: 13, height: 1.45)),
            ]),
          )),
        ]),
      ),
    );
  }
}

/// Which prayer, when, where. The time comes filled in from the prayer times of the chosen city.
/// With [current], only the time, the place and the detail.
class _MeetingSheet extends ConsumerStatefulWidget {
  const _MeetingSheet({this.current});
  final Json? current;
  @override
  ConsumerState<_MeetingSheet> createState() => _MeetingSheetState();
}

class _MeetingSheetState extends ConsumerState<_MeetingSheet> {
  late String _prayer;
  late DateTime _when;
  late final TextEditingController _place = TextEditingController(text: _now('place'));
  late final TextEditingController _note = TextEditingController(text: _now('note'));
  String _side = 'men';

  String _now(String key) => widget.current == null ? '' : jString(widget.current!, key);

  @override
  void initState() {
    super.initState();
    final c = widget.current;
    if (c != null) {
      _prayer = jString(c, 'prayer');
      _when = _at(c);
    } else {
      final next = prayerSchedule(ref.read(prayerCityProvider), DateTime.now()).next ?? Prayer.subh;
      _prayer = _daily.entries.firstWhere((e) => e.value == next).key;
      _when = _suggest(_prayer);
    }
  }

  @override
  void dispose() {
    _place.dispose();
    _note.dispose();
    super.dispose();
  }

  /// The next time of this prayer in the person's city, on [day] when given.
  DateTime _suggest(String id, [DateTime? day]) {
    final city = ref.read(prayerCityProvider);
    final now = DateTime.now();
    final local = city.local(now.toUtc());
    var d = day == null ? DateTime.utc(local.year, local.month, local.day) : DateTime.utc(day.year, day.month, day.day);
    if (id == 'jumua') {
      while (d.weekday != DateTime.friday) {
        d = d.add(const Duration(days: 1));
      }
    }
    if (id == 'eid') {
      d = day == null ? d.add(const Duration(days: 1)) : d;
      return DateTime(d.year, d.month, d.day, 9);
    }
    DateTime of(DateTime d) {
      final p = switch (id) { 'jumua' => Prayer.dhuhr, 'tarawih' => Prayer.isha, _ => _daily[id]! };
      final t = prayerTimes(city, d).times[p]!.add(Duration(minutes: id == 'tarawih' ? 30 : 0));
      final m = (t.minute / 5).ceil() * 5; // to the next five minutes
      return t.subtract(Duration(minutes: t.minute, seconds: t.second)).add(Duration(minutes: m)).toLocal();
    }

    final at = of(d);
    return day == null && at.isBefore(now) ? of(d.add(Duration(days: id == 'jumua' ? 7 : 1))) : at;
  }

  Future<void> _day() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context, initialDate: _when, firstDate: now, lastDate: now.add(const Duration(days: 59)));
    if (d != null && mounted) {
      setState(() => _when = DateTime(d.year, d.month, d.day, _when.hour, _when.minute));
    }
  }

  Future<void> _time() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_when));
    if (t != null && mounted) {
      setState(() => _when = DateTime(_when.year, _when.month, _when.day, t.hour, t.minute));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final locale = intlLocaleFor(Localizations.localeOf(context));
    final style = Theme.of(context).textTheme.titleMedium;
    final edit = widget.current != null;
    final past = _when.isBefore(DateTime.now().subtract(const Duration(minutes: 5)));
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: <Widget>[
        if (!edit) ...<Widget>[
          Text(l.pgWhich, style: style),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: <Widget>[
            for (final p in _all)
              ChoiceChip(
                key: Key('prayer-$p'),
                label: Text(groupPrayerName(context, p)),
                selected: _prayer == p,
                onSelected: (_) => setState(() {
                  _prayer = p;
                  _when = _suggest(p);
                }),
              ),
          ]),
          const SizedBox(height: 18),
        ],
        Text(l.pgWhen, style: style),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(
            flex: 3,
            child: OutlinedButton.icon(
              onPressed: _day,
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text(DateFormat.MMMEd(locale).format(_when)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: OutlinedButton.icon(
              onPressed: _time,
              icon: const Icon(Icons.schedule, size: 18),
              label: Text(DateFormat.Hm(locale).format(_when)),
            ),
          ),
        ]),
        if (past)
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(l.pgBadTime, style: const TextStyle(color: NafarColors.danger))),
        const SizedBox(height: 18),
        Text(l.pgWhere, style: style),
        const SizedBox(height: 8),
        TextField(
          key: const Key('prayer-place'),
          controller: _place,
          maxLength: 160,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(hintText: l.pgWhereHint, counterText: ''),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _note,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: l.pgNote, counterText: ''),
        ),
        if (!edit) ...<Widget>[
          const SizedBox(height: 18),
          Text(l.pgSide, style: style),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: <ButtonSegment<String>>[
              ButtonSegment<String>(value: 'men', label: Text(l.pgMen, textAlign: TextAlign.center)),
              ButtonSegment<String>(value: 'women', label: Text(l.pgWomen, textAlign: TextAlign.center)),
            ],
            selected: <String>{_side},
            onSelectionChanged: (s) => setState(() => _side = s.first),
          ),
        ],
        const SizedBox(height: 22),
        FilledButton(
          key: const Key('prayer-publish'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
          onPressed: past || _place.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, <String, dynamic>{
                    if (!edit) ...<String, dynamic>{'prayer': _prayer, 'side': _side},
                    'at': _when.toUtc().toIso8601String(),
                    'place': _place.text.trim(),
                    'note': _note.text.trim(),
                  }),
          child: Text(edit ? l.pgSave : l.pgPublish),
        ),
      ]),
    );
  }
}

/// One meeting. Someone who holds the link and is not in yet sees the invitation and an empty rug.
class PrayerMeetingScreen extends ConsumerStatefulWidget {
  const PrayerMeetingScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<PrayerMeetingScreen> createState() => _PrayerMeetingScreenState();
}

class _PrayerMeetingScreenState extends ConsumerState<PrayerMeetingScreen> with CircleLive {
  @override
  String get kind => 'prayers';
  @override
  String get circleId => widget.id;

  Future<void> _share(Json d) => shareText(context, <String?>[
        context.l10n.pgShareText(
            groupPrayerName(context, jString(d, 'prayer')), prayerMoment(context, _at(d)), jString(d, 'place')),
        appLink(Routes.prayerMeeting(widget.id)),
      ]);

  Future<void> _byName() async {
    final n = await showInvitePeopleSheet(context, hint: context.l10n.khatmInviteHint, max: 50, onInvite: (people) async {
      await api.step(kind, circleId, 'invite', <String, dynamic>{
        'ids': <String>[for (final p in people) p.userId],
      });
      return people.length;
    });
    if (n != null && n > 0 && mounted) circleNotice(context, context.l10n.inviteSent(n));
  }

  Future<void> _imam(List<Json> members) async {
    final to = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .7),
          child: ListView(shrinkWrap: true, children: <Widget>[
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(c.l10n.pgImamPick, style: Theme.of(c).textTheme.titleLarge)),
            ListTile(title: Text(c.l10n.pgImamPlace), onTap: () => Navigator.pop(c, '')),
            for (final m in members)
              ListTile(title: Text(jString(m, 'name')), onTap: () => Navigator.pop(c, jString(m, 'id'))),
          ]),
        ),
      ),
    );
    if (to != null && mounted) await step('imam', <String, dynamic>{'to': to.isEmpty ? null : to});
  }

  Future<void> _edit(Json d) async {
    final e = await showModalBottomSheet<Json>(
        context: context, isScrollControlled: true, showDragHandle: true, useSafeArea: true,
        builder: (_) => _MeetingSheet(current: d));
    if (e != null && mounted) await step('edit', e);
  }

  Future<void> _leave() async {
    if (await step('leave') != null && mounted) {
      context.canPop() ? context.pop() : context.go(Routes.prayers);
    }
  }

  Future<void> _maps(String place) async {
    final ok = await launchUrl(Uri.https('www.google.com', '/maps/search/', <String, String>{'api': '1', 'query': place}),
        mode: LaunchMode.externalApplication);
    if (!ok && mounted) circleNotice(context, context.l10n.circleError);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final d = data, seen = data ?? door;
    if (seen == null || gone) {
      return Scaffold(
        backgroundColor: NafarBrand.emerald,
        appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white),
        body: waiting(context),
      );
    }
    final text = Theme.of(context).textTheme;
    final at = _at(seen), left = at.difference(DateTime.now());
    final open = d == null ? seen['open'] == true : jString(d, 'phase') == 'open' && left > const Duration(hours: -2);
    final cancelled = d != null && jString(d, 'phase') != 'open';
    final members = d == null ? const <Json>[] : jList(d, 'members');
    final me = d == null ? '' : jString(d, 'me');
    final boss = d != null && jString(d, 'owner') == me;
    final imam = d == null ? null : jStringOrNull(d, 'imam');
    Place place(Json m) =>
        (name: jString(m, 'name'), women: jString(m, 'side') == 'women', me: jString(m, 'id') == me);
    final leader = members.where((m) => jString(m, 'id') == imam).firstOrNull;
    final note = jString(seen, 'note');
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        actions: <Widget>[
          if (d != null && open)
            PopupMenuButton<VoidCallback>(
              key: const Key('prayer-menu'),
              onSelected: (f) => f(),
              itemBuilder: (_) => <PopupMenuEntry<VoidCallback>>[
                if (boss) ...<PopupMenuEntry<VoidCallback>>[
                  PopupMenuItem<VoidCallback>(value: () => _edit(d), child: Text(l.pgEdit)),
                  PopupMenuItem<VoidCallback>(value: () => _imam(members), child: Text(l.pgImamPick)),
                  PopupMenuItem<VoidCallback>(
                    value: () async {
                      if (await askYes(context, l.pgCancelAsk, l.pgCancel) && mounted) await step('cancel');
                    },
                    child: Text(l.pgCancel),
                  ),
                ] else
                  PopupMenuItem<VoidCallback>(value: _leave, child: Text(l.pgLeave)),
              ],
            ),
        ],
      ),
      body: ListView(padding: EdgeInsets.zero, children: <Widget>[
        _Court(
          rows: PrayerRows(
            places: d == null
                ? const <Place>[
                    (name: null, women: false, me: false),
                    (name: null, women: false, me: true),
                    (name: null, women: false, me: false),
                  ]
                : <Place>[for (final m in members) if (jString(m, 'id') != imam) place(m)],
            imam: leader == null ? null : place(leader),
            onImam: boss && open ? () => _imam(members) : null,
          ),
        ),
        _column(Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            if (d == null) ...<Widget>[
              Text(l.pgDoor(jString(seen, 'host')), textAlign: TextAlign.center, style: text.titleMedium),
              const SizedBox(height: 6),
            ],
            Text(groupPrayerName(context, jString(seen, 'prayer')),
                textAlign: TextAlign.center, style: text.displaySmall),
            const SizedBox(height: 4),
            Text(prayerMoment(context, at),
                key: const Key('prayer-when'), textAlign: TextAlign.center,
                style: text.titleLarge?.copyWith(fontFeatures: const <FontFeature>[FontFeature.liningFigures()])),
            const SizedBox(height: 4),
            Text(
              cancelled
                  ? l.pgCancelled
                  : left > Duration.zero
                      ? left < const Duration(hours: 24) ? l.pgIn(delayText(context, left)) : ''
                      : left > const Duration(minutes: -30) ? l.pgNow : l.pgPast,
              textAlign: TextAlign.center,
              style: TextStyle(color: cancelled ? NafarColors.danger : NafarColors.textMuted, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            Material(
              color: NafarColors.surface,
              borderRadius: BorderRadius.circular(NafarRadius.card),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: const Icon(Icons.place_outlined),
                title: Text(jString(seen, 'place'), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: note.isEmpty ? null : Text(note),
                trailing: TextButton(onPressed: () => _maps(jString(seen, 'place')), child: Text(l.pgMaps)),
              ),
            ),
            const SizedBox(height: 18),
            if (d == null && !open) Text(l.pgDoorShut, textAlign: TextAlign.center),
            if (d == null && open) ...<Widget>[
              Text(l.pgComing(jInt(seen, 'people')), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('circle-join'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
                onPressed: busy ? null : () => step('join', <String, dynamic>{'side': 'men'}),
                child: Text(l.pgJoinMen),
              ),
              const SizedBox(height: 10),
              FilledButton(
                key: const Key('circle-join-women'),
                style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 54), backgroundColor: const Color(0xFF7A2A33), foregroundColor: Colors.white),
                onPressed: busy ? null : () => step('join', <String, dynamic>{'side': 'women'}),
                child: Text(l.pgJoinWomen),
              ),
            ],
            if (d != null) ...<Widget>[
              if (open) ...<Widget>[
                FilledButton.icon(
                  key: const Key('prayer-share'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
                  onPressed: () => _share(d),
                  icon: const Icon(Icons.ios_share, size: 20),
                  label: Text(l.khatmShareLink),
                ),
                TextButton(onPressed: _byName, child: Text(l.khatmByName)),
                const SizedBox(height: 12),
              ],
              Text(l.pgComing(members.length),
                  style: text.titleLarge?.copyWith(fontFeatures: const <FontFeature>[FontFeature.liningFigures()])),
              const SizedBox(height: 4),
              Text(leader == null ? l.pgImamNone : '${l.pgImam} · ${jString(leader, 'name')}',
                  style: const TextStyle(color: NafarColors.textMuted)),
              for (final side in <String>['men', 'women'])
                if (members.any((m) => jString(m, 'side') == side)) ...<Widget>[
                  const SizedBox(height: 16),
                  Text(side == 'men' ? l.pgMen : l.pgWomen, style: text.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    <String>[
                      for (final m in members)
                        if (jString(m, 'side') == side)
                          jString(m, 'id') == me ? l.khatmYou(jString(m, 'name')) : jString(m, 'name'),
                    ].join('\n'),
                    style: const TextStyle(height: 1.75, fontSize: 16),
                  ),
                ],
            ],
            const SizedBox(height: 24),
            Text(l.pgOnSite, style: const TextStyle(color: NafarColors.textMuted, fontSize: 13, height: 1.45)),
          ]),
        )),
      ]),
    );
  }
}
