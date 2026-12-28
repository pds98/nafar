part of 'dhikr.dart';

/// The group's page: who is there, what I have to do, who does what.
extension _Board on _DhikrCircleScreenState {
  Widget _board(_Map g) {
    final l = context.l10n;
    final me = g['me'] as String, owner = g['owner'] == me, phase = g['phase'];
    final people = g['members'] as _Map;
    final done = (g['done'] as List<dynamic>).cast<String>();
    final split = (g['split'] as List<dynamic>? ?? const <dynamic>[]).cast<_Map>();
    final tasks = (g['tasks'] as List<dynamic>).cast<_Map>();
    final waiting = phase == 'waiting', active = phase == 'active';
    final size = math.max(g['size'] as int? ?? people.length, people.length);
    final assigned = <String>{for (final t in split) ...(t['shares'] as _Map).keys};
    final mine = tasks.where((t) => (t['shares'] as _Map).containsKey(me)).toList();
    final ready = mine.isNotEmpty && mine.every((t) => (t['counts'] as _Map)[me] == (t['shares'] as _Map)[me]);
    final invited = (g['invited'] as _Map? ?? const <String, dynamic>{}).values;
    final total = split.fold<int>(0, (n, t) => n + (t['total'] as int));
    final said = g['said'] as int?;
    final ids = waiting ? people.keys.toList() : assigned.toList();
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: <Widget>[
          _Velvet(
            dim: .62,
            child: SafeArea(
              bottom: false,
              child: Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      if (Navigator.of(context).canPop()) const BackButton(color: Colors.white) else const SizedBox(width: 48),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            g['name'] as String,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: NafarTypography.displayFamily,
                              fontSize: 27,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _load,
                        tooltip: l.dhikrRefresh,
                        icon: const Icon(Icons.refresh, color: Colors.white),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 30),
                    child: _Circle(
                      names: <String?>[
                        for (final id in ids) people[id] as String?,
                        if (waiting)
                          for (var i = people.length; i < size; i++) null,
                      ],
                      done: <int>{
                        for (final (i, id) in ids.indexed)
                          if (done.contains(id)) i,
                      },
                      progress: waiting
                          ? 0
                          : (said != null && total > 0 ? said / total : (active ? _my(mine, me) : 1)),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (phase == 'closed') const Icon(Icons.check_circle, color: NafarBrand.goldLight, size: 34),
                          Text(
                            waiting ? '${people.length}/$size' : _num(said ?? total),
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 46,
                              height: 1.05,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            waiting
                                ? l.dhikrHere
                                : (said != null ? l.dhikrTogether(_num(total)) : (active ? l.dhikrToSay : l.dhikrClosed)),
                            style: const TextStyle(fontSize: 14, color: NafarBrand.goldLight, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (pending) const LinearProgressIndicator(),
                    if (failed) Text(l.dhikrStale, style: const TextStyle(color: NafarColors.danger)),
                    if (phase == 'closed') ...<Widget>[
                      const SizedBox(height: 14),
                      _Panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text('${people[g['owner']]}', style: const TextStyle(color: _muted)),
                            const SizedBox(height: 4),
                            Text(
                              g['message'] as String,
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.35),
                            ),
                            const SizedBox(height: 10),
                            ..._voiceButtons(g),
                          ],
                        ),
                      ),
                    ],
                    if (waiting && owner && people.length < size) ...<Widget>[
                      const SizedBox(height: 14),
                      Text(l.dhikrInviteOthers, textAlign: TextAlign.center, style: const TextStyle(height: 1.35)),
                      const SizedBox(height: 12),
                    ] else if (waiting && owner)
                      const SizedBox(height: 14),
                    if (waiting && owner) ...<Widget>[
                      ..._invitations(g),
                      const SizedBox(height: 8),
                      if (invited.isNotEmpty)
                        Text(l.dhikrInvitedList(invited.join(' · ')), style: const TextStyle(color: _muted)),
                      Text(l.dhikrPrivate, style: const TextStyle(color: _muted, fontSize: 13, height: 1.35)),
                    ],
                    if (waiting && split.isNotEmpty) ...<Widget>[
                      _Heading(l.dhikrTodoWaiting(size)),
                      _Panel(
                        child: Column(
                          children: <Widget>[
                            for (final t in split)
                              if ((t['shares'] as _Map)[me] case final int n) _shareLine(t, n),
                          ],
                        ),
                      ),
                    ],
                    if (!waiting && mine.isNotEmpty) ...<Widget>[
                      _Heading(done.contains(me) ? l.dhikrMineDone : l.dhikrTodo),
                      for (final t in mine) _todo(t, me, active && !done.contains(me)),
                      if (active) ..._confirmMine(ready, done.contains(me)),
                    ],
                    if (active && mine.isEmpty) Padding(padding: const EdgeInsets.only(top: 14), child: Text(l.dhikrNoShare)),
                    if (split.isNotEmpty) ...<Widget>[
                      _Heading(l.dhikrSharing),
                      for (final (i, t) in split.indexed)
                        _Table(
                          key: ValueKey<int>(i),
                          task: t,
                          people: people,
                          me: me,
                          counts: owner && active
                              ? <String, int>{
                                  for (final e in ((tasks[i]['counts'] as _Map?) ?? const <String, dynamic>{}).entries)
                                    e.key: e.value as int,
                                }
                              : null,
                          done: done,
                        ),
                    ],
                    if (waiting && owner)
                      OutlinedButton.icon(
                        key: const Key('dhikr-plan'),
                        icon: const Icon(Icons.tune),
                        label: Text(split.isEmpty ? l.dhikrPickOne : l.dhikrComposeEdit),
                        onPressed: pending ? null : () => _plan(g),
                      ),
                    if (waiting && !owner)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(l.dhikrPreparing, textAlign: TextAlign.center, style: const TextStyle(color: _muted)),
                      ),
                    if (owner && active) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        l.dhikrConfirmations(done.length, assigned.length),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      ..._closing(g, assigned, done),
                    ],
                    ..._challenge(g, mine.isNotEmpty),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: waiting && owner && split.isNotEmpty
          ? _Footer(
              children: <Widget>[
                FilledButton(
                  key: const Key('dhikr-go'),
                  onPressed: pending ? null : () => _go(g, size),
                  child: Text(l.dhikrGo),
                ),
              ],
            )
          : null,
    );
  }

  /// The invitation: who invites, what my share would be, one button. Nothing to set up.
  Widget _door(_Map d) {
    final l = context.l10n;
    final open = d['phase'] == 'waiting';
    final share = (d['share'] as List<dynamic>? ?? const <dynamic>[]).cast<_Map>();
    const white = TextStyle(color: Colors.white, fontSize: 16, height: 1.35);
    return _Velvet(
      dim: .3,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (Navigator.of(context).canPop()) const BackButton(color: Colors.white),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(l.dhikrDoor(d['host'] as String), textAlign: TextAlign.center, style: white),
                        const SizedBox(height: 8),
                        Text(
                          d['name'] as String,
                          textAlign: TextAlign.center,
                          style: white.copyWith(
                            fontFamily: NafarTypography.displayFamily,
                            fontSize: 38,
                            height: 1.1,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 24),
                        if (share.isNotEmpty)
                          _Panel(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Text(
                                  l.dhikrTodoWaiting(d['size'] as int),
                                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 6),
                                for (final t in share) _shareLine(t, t['mine'] as int),
                              ],
                            ),
                          )
                        else
                          Text(open ? l.dhikrDoorHint : l.dhikrDoorShut, textAlign: TextAlign.center, style: white),
                        const SizedBox(height: 14),
                        if (open)
                          FilledButton(
                            key: const Key('dhikr-join'),
                            style: FilledButton.styleFrom(
                              backgroundColor: NafarBrand.goldLight,
                              foregroundColor: NafarBrand.emerald,
                            ),
                            onPressed: pending ? null : () => _edit('join'),
                            child: Text(l.dhikrJoin),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _my(List<_Map> mine, String me) {
    var goal = 0, count = 0;
    for (final t in mine) {
      goal += (t['shares'] as _Map)[me] as int;
      count += (t['counts'] as _Map)[me] as int? ?? 0;
    }
    return goal == 0 ? 0 : count / goal;
  }

  /// The organizer changes the dhikr or the number of people before the start.
  Future<void> _plan(_Map g) async {
    revision++; // a refresh under way must not bring the old plan back
    final saved = await Navigator.of(context).push(MaterialPageRoute<_Map>(builder: (_) => _Compose(circle: g)));
    if (mounted && saved != null) _show(saved);
  }

  /// Shares are final once started: with people missing, says so and shows the new division.
  Future<void> _go(_Map g, int size) async {
    final l = context.l10n;
    final people = g['members'] as _Map;
    final plan = <DhikrItem>[for (final m in g['plan'] as List<dynamic>) DhikrItem.of(m as _Map)];
    final question = people.length < size
        ? <String>[
            l.dhikrGoFewer(people.length, size),
            '',
            for (final (i, s) in dhikrSplit(plan, people.keys).indexed)
              '${plan[i].label} : ${_num(plan[i].total)} ÷ ${s.length} = ${_each(l, plan[i].total, s.length)}',
          ].join('\n')
        : l.dhikrGoAsk;
    if (await _confirm(context, question, l.dhikrGo) && mounted) {
      await _edit('launch', <String, dynamic>{'roster': people.keys.toList()});
    }
  }

  /// 50 times this, out of 100 for two.
  Widget _shareLine(_Map t, int n) {
    final shares = t['people'] as int? ?? (t['shares'] as _Map).length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: <Widget>[
          _BigShare(n),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _Words(t['label'] as String),
                Text(
                  '${_num(t['total'] as int)} ÷ $shares',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: _muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _todo(_Map t, String me, bool open) {
    final l = context.l10n;
    final goal = (t['shares'] as _Map)[me] as int, count = (t['counts'] as _Map)[me] as int? ?? 0;
    final split = (group!['split'] as List<dynamic>).cast<_Map>();
    final all = split[(t['index'] as int).clamp(0, split.length - 1)];
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _shareLine(all, goal),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: count / goal,
              minHeight: 9,
              color: NafarBrand.gold,
              backgroundColor: NafarBrand.sage,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${_num(count)} / ${_num(goal)}',
                  textDirection: TextDirection.ltr,
                  textAlign: Directionality.of(context) == TextDirection.rtl ? TextAlign.right : TextAlign.left,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (count >= goal || !open)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (count >= goal || (group!['done'] as List<dynamic>).contains(me)) ...<Widget>[
                      const Icon(Icons.check_circle, color: NafarBrand.emerald),
                      const SizedBox(width: 6),
                      Text(l.dhikrShareDone, style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ],
                )
              else
                FilledButton.icon(
                  key: Key("dhikr-count-${t['index']}"),
                  onPressed: pending ? null : () => _count(t),
                  icon: const Icon(Icons.touch_app_outlined),
                  label: Text(l.dhikrCount),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The number a person has to say, as large as it matters.
class _BigShare extends StatelessWidget {
  const _BigShare(this.n);
  final int n;

  @override
  Widget build(BuildContext context) => Container(
    width: 92,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[NafarBrand.emerald2, NafarBrand.emerald],
      ),
      borderRadius: BorderRadius.circular(18),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        children: <Widget>[
          Text(
            _num(n),
            style: const TextStyle(fontSize: 34, height: 1.05, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          Text(context.l10n.dhikrTimesWord, style: const TextStyle(color: NafarBrand.goldLight, fontWeight: FontWeight.w600)),
        ],
      ),
    ),
  );
}

/// One dhikr, its division, and each person's number. The organizer also sees how far each one is.
class _Table extends StatefulWidget {
  const _Table({
    required this.task,
    required this.people,
    required this.me,
    required this.counts,
    required this.done,
    super.key,
  });
  final _Map task, people;
  final String me;
  final Map<String, int>? counts;
  final List<String> done;

  @override
  State<_Table> createState() => _TableState();
}

class _TableState extends State<_Table> {
  static const _few = 6;
  bool all = false;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final shares = (widget.task['shares'] as _Map).cast<String, int>();
    // My own line first, then the others in the order they came.
    final ids = <String>[
      if (shares.containsKey(widget.me)) widget.me,
      ...shares.keys.where((k) => k != widget.me),
    ];
    final shown = all || ids.length <= _few + 1 ? ids : ids.take(_few).toList();
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _Words(widget.task['label'] as String),
          const SizedBox(height: 10),
          _Division(widget.task['total'] as int, shares.length),
          const SizedBox(height: 6),
          for (final id in shown) _row(l, id, shares[id]!),
          if (shown.length < ids.length)
            TextButton(onPressed: () => setState(() => all = true), child: Text(l.dhikrSeeAll(ids.length))),
        ],
      ),
    );
  }

  Widget _row(AppLocalizations l, String id, int n) {
    final name = widget.people[id] as String?;
    final mine = id == widget.me;
    final said = widget.counts?[id] ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: name == null ? NafarBrand.sage : NafarBrand.emerald,
            ),
            child: name == null
                ? const Icon(Icons.person_outline, size: 18, color: _muted)
                : Text(
                    initialsOf(name),
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: NafarBrand.ivory),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  mine ? l.dhikrYou : (name ?? l.dhikrAwaited),
                  style: TextStyle(
                    fontWeight: mine ? FontWeight.w800 : FontWeight.w500,
                    color: name == null ? _muted : NafarColors.ink,
                  ),
                ),
                if (widget.counts != null) ...<Widget>[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: said / n,
                    minHeight: 4,
                    color: NafarBrand.gold,
                    backgroundColor: NafarBrand.sage,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (widget.done.contains(id))
            const Padding(
              padding: EdgeInsetsDirectional.only(end: 6),
              child: Icon(Icons.check_circle, size: 20, color: NafarBrand.emerald),
            ),
          Text(
            _num(n),
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: NafarBrand.emerald),
          ),
        ],
      ),
    );
  }
}
