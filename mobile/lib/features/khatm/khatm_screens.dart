import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../core/l10n/l10n.dart';
import '../../core/models/json.dart';
import '../../core/router/routes.dart';
import '../../core/theme/tokens.dart';
import '../circles/circles_api.dart';
import '../mushaf/application/book_controllers.dart';
import '../watch/presentation/share_invite.dart';
import 'juz.dart';
import 'juz_ring.dart';
import 'khatm_open.dart';

const _wood = Color(0xFF140E0A);
const _card = Color(0xFF211812);
const _ivory = NafarBrand.ivory;
const _gold = NafarBrand.goldLight;
const _soft = Color(0xFFCDBFA9);

/// A night library: dark, warm, the same in light and dark mode.
ThemeData _night(BuildContext context) {
  final base = Theme.of(context);
  return base.copyWith(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: _wood,
    textTheme: base.textTheme.apply(bodyColor: _ivory, displayColor: _ivory),
    iconTheme: const IconThemeData(color: _ivory),
    dialogTheme: const DialogThemeData(
        backgroundColor: Color(0xFF241A14), contentTextStyle: TextStyle(color: _ivory, fontSize: 16, height: 1.4)),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          backgroundColor: _gold, foregroundColor: const Color(0xFF23160A), minimumSize: const Size(0, 54)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          foregroundColor: _ivory, side: const BorderSide(color: Color(0x66E2C68B)), minimumSize: const Size(0, 50)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: _gold)),
  );
}

/// The room and its table; the volumes stand on the front edge.
class _Library extends StatelessWidget {
  const _Library({required this.height, required this.child});
  final double height;
  final Widget child;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: Stack(fit: StackFit.expand, children: <Widget>[
          SoftSides(
            image: 'assets/images/juz/library.webp',
            pictureWidth: height * 1.05,
            child: Image.asset('assets/images/juz/library.webp',
                fit: BoxFit.cover, alignment: Alignment.bottomCenter),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[Color(0x99140E0A), Color(0x00140E0A), Color(0x00140E0A), _wood],
                stops: <double>[0, .22, .9, 1],
              ),
            ),
          ),
          child,
        ]),
      );
}

double _stage(BuildContext context) {
  final s = MediaQuery.sizeOf(context);
  return math.min(s.height * .56, s.width * 1.22).clamp(300.0, 620.0).roundToDouble();
}

Widget _column(Widget child) =>
    Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: child));

/// "Coran en groupe": my readings, and one button to start another.
class KhatmHome extends ConsumerStatefulWidget {
  const KhatmHome({super.key});
  @override
  ConsumerState<KhatmHome> createState() => _KhatmHomeState();
}

class _KhatmHomeState extends ConsumerState<KhatmHome> {
  List<Json>? _list;
  bool _failed = false;
  int _at = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final l = await ref.read(circlesApiProvider).list('khatm');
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

  Future<void> _new() async {
    final l = context.l10n;
    final name = await askLine(context, l.khatmNameAsk, example: l.khatmNameHint, ok: l.khatmNew, max: 90);
    if (name == null || !mounted) return;
    final d = await withFirstName(
        context, (me) => ref.read(circlesApiProvider).create('khatm', <String, dynamic>{'name': name, ...me}));
    if (d != null && mounted) await _open(jString(d, 'id'));
  }

  Future<void> _open(String id) async {
    await context.push(Routes.khatmGroup(id));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: _night(context),
        child: Builder(builder: (context) {
          final l = context.l10n;
          final text = Theme.of(context).textTheme;
          return Scaffold(
            extendBodyBehindAppBar: true,
            appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: _ivory, title: Text(l.khatmTitle)),
            body: RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: EdgeInsets.zero, children: <Widget>[
                _Library(
                  height: _stage(context),
                  child: Padding(
                    padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 60, bottom: 26),
                    child: JuzRing(
                      // The shop window: all emerald, to turn with a finger.
                      tones: List<JuzTone>.filled(30, JuzTone.mine),
                      labels: <String>[for (var i = 1; i <= 30; i++) l.khatmJuz('$i')],
                      selected: _at,
                      onSelect: (i) => setState(() => _at = i),
                      onOpen: () => Navigator.of(context, rootNavigator: true)
                          .push(MaterialPageRoute<void>(builder: (_) => JuzReader(n: _at + 1))),
                    ),
                  ),
                ),
                _column(Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                    Text(l.khatmIntro, textAlign: TextAlign.center, style: text.titleLarge?.copyWith(height: 1.3)),
                    const SizedBox(height: 20),
                    FilledButton(key: const Key('khatm-new'), onPressed: _new, child: Text(l.khatmNew)),
                    if (_failed) TextButton(onPressed: _load, child: Text(l.circleError, textAlign: TextAlign.center)),
                    if (_list?.isNotEmpty ?? false) ...<Widget>[
                      const SizedBox(height: 30),
                      Text(l.khatmMine, style: text.titleMedium),
                      const SizedBox(height: 10),
                      for (final g in _list!)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: _card,
                            borderRadius: BorderRadius.circular(NafarRadius.card),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                              title: Text(jString(g, 'name'),
                                  style: const TextStyle(color: _ivory, fontWeight: FontWeight.w700)),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                                  Text(l.khatmRow(jInt(g, 'people'), jInt(g, 'done')),
                                      style: const TextStyle(color: _soft)),
                                  const SizedBox(height: 8),
                                  _Bar(jInt(g, 'done') / 30),
                                ]),
                              ),
                              trailing: const Icon(Icons.chevron_right, color: _soft),
                              onTap: () => _open(jString(g, 'id')),
                            ),
                          ),
                        ),
                    ],
                  ]),
                )),
              ]),
            ),
          );
        }),
      );
}

class _Bar extends StatelessWidget {
  const _Bar(this.value);
  final double value;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
            value: value, minHeight: 5, color: _gold, backgroundColor: const Color(0x33E2C68B)),
      );
}

/// One shared reading. Someone who holds the link and is not in yet sees the door.
class KhatmScreen extends ConsumerStatefulWidget {
  const KhatmScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<KhatmScreen> createState() => _KhatmScreenState();
}

class _KhatmScreenState extends ConsumerState<KhatmScreen> with CircleLive {
  @override
  String get kind => 'khatm';
  @override
  String get circleId => widget.id;

  int? _picked;

  Future<void> _read(Khatm k, Juz j) async {
    final mine = j.who == k.me && !j.done && k.open;
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
      builder: (_) => JuzReader(
        n: j.n,
        from: mine ? j.pages : 0,
        onRead: !mine
            ? null
            : (pages, done) async {
                if (done) return _done(j.n, pages);
                await api.step(kind, circleId, 'read', <String, dynamic>{'juz': j.n, 'pages': pages});
                return true;
              },
      ),
    ));
    if (mounted) await load();
  }

  Future<bool> _done(int n, int pages) async {
    final d = await step('read', <String, dynamic>{'juz': n, 'pages': pages, 'done': true});
    if (d == null) return false;
    unawaited(HapticFeedback.mediumImpact());
    if (mounted) setState(() => _picked = (Khatm(d).mine?.n ?? n) - 1);
    return true;
  }

  Future<void> _give(Khatm k, Juz j) async {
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
              child: Text(c.l10n.khatmGiveAsk(j.n), style: Theme.of(c).textTheme.titleLarge),
            ),
            for (final m in k.members.entries)
              if (m.key != j.who)
                ListTile(
                  title: Text(m.key == k.me ? c.l10n.khatmYou(m.value) : m.value),
                  subtitle: Text(juzRuns(c, k.of(m.key).map((x) => x.n))),
                  onTap: () => Navigator.pop(c, m.key),
                ),
          ]),
        ),
      ),
    );
    if (to != null && mounted) await step('give', <String, dynamic>{'juz': j.n, 'to': to});
  }

  Future<void> _share(Khatm k) => shareText(context, <String?>[
        context.l10n.khatmShareText(k.name),
        appLink(Routes.khatmGroup(k.id)),
      ], subject: k.name);

  Future<void> _byName(Khatm k) => showInvitePeopleSheet(context, hint: context.l10n.khatmInviteHint, max: 50,
      onInvite: (people) async {
        await api.step(kind, circleId, 'invite', <String, dynamic>{
          'ids': <String>[for (final p in people) p.userId],
        });
        return people.length;
      }).then((n) {
        if (n != null && n > 0 && mounted) circleNotice(context, context.l10n.inviteSent(n));
      });

  Future<void> _close() async {
    final l = context.l10n;
    final msg = await askLine(context, l.khatmCloseAsk, initial: l.khatmThanks, ok: l.khatmClose, max: 800, lines: 4);
    if (msg != null && mounted) await step('close', <String, dynamic>{'message': msg});
  }

  Future<void> _leave() async {
    final l = context.l10n;
    if (!await askYes(context, l.khatmLeaveAsk, l.circleLeave) || !mounted) return;
    if (await step('leave') != null && mounted) {
      context.canPop() ? context.pop() : context.go(Routes.khatm);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: _night(context),
        child: Builder(builder: (context) {
          final d = data;
          if (d == null) {
            return Scaffold(
              extendBodyBehindAppBar: true,
              appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: _ivory),
              body: door == null || gone ? waiting(context) : _door(context, door!),
            );
          }
          return _group(context, Khatm(d));
        }),
      );

  Widget _door(BuildContext context, Json d) {
    final l = context.l10n;
    final text = Theme.of(context).textTheme;
    final open = d['open'] == true;
    return ListView(padding: EdgeInsets.zero, children: <Widget>[
      _Library(
        height: (_stage(context) * 1.05).roundToDouble(),
        child: Padding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 50, bottom: 26),
          child: JuzRing(
            tones: List<JuzTone>.filled(30, JuzTone.mine),
            labels: <String>[for (var i = 1; i <= 30; i++) l.khatmJuz('$i')],
            selected: _picked ?? 0,
            onSelect: (i) => setState(() => _picked = i),
            onOpen: () {},
          ),
        ),
      ),
      _column(Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(jString(d, 'name'), textAlign: TextAlign.center, style: text.headlineMedium),
          const SizedBox(height: 10),
          Text(l.khatmDoor(jString(d, 'host')), textAlign: TextAlign.center, style: text.titleMedium),
          const SizedBox(height: 6),
          Text(open ? l.khatmDoorShare(math.max(1, 30 ~/ (jInt(d, 'people') + 1))) : l.khatmDoorShut,
              textAlign: TextAlign.center, style: const TextStyle(color: _soft)),
          const SizedBox(height: 24),
          if (open)
            FilledButton(
              key: const Key('circle-join'),
              onPressed: busy ? null : () async {
                final d = await step('join');
                if (d != null && mounted) setState(() => _picked = null);
              },
              child: Text(l.circleJoin),
            ),
        ]),
      )),
    ]);
  }

  String _state(BuildContext context, Khatm k, Juz j) {
    final l = context.l10n;
    final name = k.members[j.who];
    if (j.done) return j.who == k.me ? l.khatmDoneYou : name == null ? l.khatmDoneAny : l.khatmDoneBy(name);
    if (j.who == k.me) return j.pages > 0 ? l.khatmYoursPages(j.pages, _total(j.n)) : l.khatmYours;
    return j.pages > 0 ? l.khatmOtherPages(name ?? '', j.pages) : l.khatmOther(name ?? '');
  }

  /// Pages of juz [n] in the Madani mushaf (20 nearly everywhere, until the index is loaded).
  int _total(int n) {
    final index = ref.read(mushafIndexProvider).valueOrNull;
    if (index == null) return 20;
    final p = juzPages(index, n);
    return p.last - p.first + 1;
  }

  Widget _group(BuildContext context, Khatm k) {
    ref.watch(mushafIndexProvider);
    final l = context.l10n;
    final text = Theme.of(context).textTheme;
    final at = _picked ?? (k.mine?.n ?? 1) - 1;
    final j = k.juz[at];
    final n = k.members.length, base = 30 ~/ n, extra = 30 % n;
    final mine = j.who == k.me;
    final act = k.open && !j.done;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: _ivory,
        title: Text(k.name),
        actions: <Widget>[
          PopupMenuButton<VoidCallback>(
            key: const Key('khatm-menu'),
            onSelected: (f) => f(),
            itemBuilder: (_) => <PopupMenuEntry<VoidCallback>>[
              if (k.boss && k.open) PopupMenuItem<VoidCallback>(value: _close, child: Text(l.khatmClose)),
              if (k.boss && (!k.open || k.complete))
                PopupMenuItem<VoidCallback>(value: () => step('again'), child: Text(l.khatmAgain)),
              if (!k.boss) PopupMenuItem<VoidCallback>(value: _leave, child: Text(l.circleLeave)),
              if (k.boss && k.open)
                for (final m in k.members.entries)
                  if (m.key != k.me)
                    PopupMenuItem<VoidCallback>(
                      value: () async {
                        if (await askYes(context, l.khatmLeaveAsk, l.khatmRemove(m.value))) {
                          await step('remove', <String, dynamic>{'to': m.key});
                        }
                      },
                      child: Text(l.khatmRemove(m.value)),
                    ),
            ],
          ),
        ],
      ),
      body: ListView(padding: EdgeInsets.zero, children: <Widget>[
        _Library(
          height: _stage(context),
          child: Padding(
            padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 58, bottom: 26),
            child: JuzRing(
              tones: <JuzTone>[
                for (final x in k.juz) x.done ? JuzTone.read : x.who == k.me ? JuzTone.mine : JuzTone.other,
              ],
              labels: <String>[for (final x in k.juz) '${l.khatmJuz('${x.n}')}. ${_state(context, k, x)}'],
              selected: at,
              onSelect: (i) => setState(() => _picked = i),
              onOpen: () => _read(k, k.juz[at]),
            ),
          ),
        ),
        _column(Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            const Wrap(alignment: WrapAlignment.center, spacing: 18, children: <Widget>[
              _Dot(Color(0xFF1E7A5A), 0), _Dot(Color(0xFF9A2B30), 1), _Dot(Color(0xFF35588C), 2), //
            ]),
            const SizedBox(height: 14),
            Text(l.khatmJuz('${j.n}'),
                textAlign: TextAlign.center,
                style: text.headlineMedium?.copyWith(fontFeatures: const <FontFeature>[FontFeature.liningFigures()])),
            const SizedBox(height: 4),
            Text(_state(context, k, j),
                key: const Key('juz-state'), textAlign: TextAlign.center, style: const TextStyle(color: _soft, fontSize: 16)),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('juz-open'),
              onPressed: () => _read(k, j),
              child: Text(!mine || !act ? l.khatmLook : j.pages > 0 ? l.khatmResume : l.khatmOpen),
            ),
            if (act && (mine || k.boss))
              Wrap(alignment: WrapAlignment.center, children: <Widget>[
                if (mine)
                  TextButton(
                    key: const Key('juz-paper'),
                    onPressed: busy
                        ? null
                        : () async {
                            if (await askYes(context, l.khatmPaperAsk(j.n), l.khatmYes)) await _done(j.n, _total(j.n));
                          },
                    child: Text(l.khatmPaper),
                  ),
                if (n > 1)
                  TextButton(
                    key: const Key('juz-give'),
                    onPressed: busy ? null : () => _give(k, j),
                    child: Text(l.khatmGive),
                  ),
              ]),
            const SizedBox(height: 22),
            if (!k.open || k.complete) ...<Widget>[
              _Panel(children: <Widget>[
                Text(k.complete ? l.khatmComplete : l.khatmClosed, style: text.titleLarge?.copyWith(color: _gold)),
                if (k.message.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(k.message)),
                if (k.boss) ...<Widget>[
                  const SizedBox(height: 14),
                  if (k.open)
                    FilledButton(onPressed: busy ? null : _close, child: Text(l.khatmClose))
                  else
                    FilledButton(onPressed: busy ? null : () => step('again'), child: Text(l.khatmAgain)),
                ],
              ]),
              const SizedBox(height: 14),
            ],
            _Panel(children: <Widget>[
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                Expanded(child: Text(l.khatmPeople, style: text.titleLarge)),
                Text(l.khatmRead(k.done), style: const TextStyle(color: _gold, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 10),
              _Bar(k.done / 30),
              const SizedBox(height: 12),
              // Once a juz is handed over the division no longer holds: the list below says who reads what.
              if (k.members.keys.every((m) => k.of(m).length == base || (extra > 0 && k.of(m).length == base + 1)))
                Text(extra == 0 ? l.khatmEven(n, base) : l.khatmUneven(n, extra, base + 1, n - extra, base),
                    key: const Key('khatm-division'), style: const TextStyle(color: _soft, height: 1.4)),
              const SizedBox(height: 8),
              for (final m in <MapEntry<String, String>>[
                ...k.members.entries.where((m) => m.key == k.me),
                ...k.members.entries.where((m) => m.key != k.me),
              ])
                _Reader(
                  name: m.key == k.me ? l.khatmYou(m.value) : m.value,
                  mine: m.key == k.me,
                  juz: k.of(m.key),
                  onTap: () {
                    final first = k.of(m.key).where((x) => !x.done).firstOrNull ?? k.of(m.key).firstOrNull;
                    if (first != null) setState(() => _picked = first.n - 1);
                  },
                ),
              if (k.open) ...<Widget>[
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  key: const Key('khatm-share'),
                  onPressed: () => _share(k),
                  icon: const Icon(Icons.ios_share, size: 20),
                  label: Text(l.khatmShareLink),
                ),
                TextButton(onPressed: () => _byName(k), child: Text(l.khatmByName)),
              ],
            ]),
          ]),
        )),
      ]),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.color, this.what);
  final Color color;
  final int what;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
      Container(
          width: 12, height: 16, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2.5))),
      const SizedBox(width: 7),
      Text(<String>[l.khatmLegendMine, l.khatmLegendOther, l.khatmLegendRead][what],
          style: const TextStyle(color: _soft, fontSize: 13)),
    ]);
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(NafarRadius.card)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}

/// One person: their juz in full words, and one small spine per juz.
class _Reader extends StatelessWidget {
  const _Reader({required this.name, required this.mine, required this.juz, required this.onTap});
  final String name;
  final bool mine;
  final List<Juz> juz;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[
            Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            if (juz.isNotEmpty)
              Text(l.khatmCount(juz.where((j) => j.done).length, juz.length),
                  style: const TextStyle(color: _soft, fontSize: 13)),
          ]),
          const SizedBox(height: 3),
          Text(juz.isEmpty ? l.khatmNone : juzRuns(context, juz.map((j) => j.n)),
              style: const TextStyle(color: _gold, fontSize: 16)),
          const SizedBox(height: 7),
          Wrap(spacing: 3, runSpacing: 3, children: <Widget>[
            for (final j in juz)
              Container(
                width: 9,
                height: 20,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: j.done ? const Color(0xFF35588C) : mine ? const Color(0xFF1E7A5A) : const Color(0xFF7C2529),
                  border: j.begun ? Border.all(color: _gold) : null,
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}
