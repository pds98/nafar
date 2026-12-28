part of 'dhikr.dart';

/// Making the group, on one page: its name, how many people, the dhikr. The division is written out as
/// the organizer chooses. Returns the group as the server saved it. With [circle], edits its plan.
class _Compose extends ConsumerStatefulWidget {
  const _Compose({this.circle});
  final _Map? circle;

  @override
  ConsumerState<_Compose> createState() => _ComposeState();
}

class _ComposeState extends ConsumerState<_Compose> {
  static const _quick = <int>[33, 100, 200, 500, 1000];
  late final people = widget.circle?['members'] as _Map? ?? const <String, dynamic>{};
  late final items = <DhikrItem>[
    for (final m in widget.circle?['plan'] as List<dynamic>? ?? const <dynamic>[]) DhikrItem.of(m as _Map),
  ];
  late int size = math.max(widget.circle?['size'] as int? ?? 2, math.max(1, people.length));
  final name = TextEditingController();
  bool busy = false;

  bool get ready => !busy && items.isNotEmpty && items.every((i) => i.valid) && size >= math.max(1, people.length);

  /// The members already in, then the places still open.
  List<String> get _ids => <String>[...people.keys, for (var i = people.length + 1; i <= size; i++) '?$i'];

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l = context.l10n;
    setState(() => busy = true);
    final plan = <String, dynamic>{'size': size, 'plan': <_Map>[for (final i in items) i.json]};
    try {
      final id = widget.circle?['id'] as String?;
      final saved = id != null
          ? (await ref.read(dioProvider).post<_Map>('/dhikr/$id', data: <String, dynamic>{'action': 'plan', ...plan})).data
          : await _named(context, ref.read(dioProvider), '/dhikr', <String, dynamic>{
              'name': name.text.trim().isEmpty ? l.dhikrDefaultName : name.text.trim(),
              ...plan,
            });
      if (mounted && saved != null) Navigator.of(context).pop(saved);
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _other() async {
    final typed = await _prompt(context, context.l10n.dhikrInvocation, limit: 140);
    if (mounted && typed != null && typed.isNotEmpty) setState(() => items.add(DhikrItem(typed, 100)));
  }

  /// Everyone, or only some: a number the app picks, or people by name once they are in.
  Future<void> _who(int index) async {
    final l = context.l10n;
    final item = items[index];
    final chosen = <String>{...?item.people};
    final picked = await showModalBottomSheet<DhikrItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, redraw) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(l.dhikrWho, style: Theme.of(c).textTheme.titleLarge),
              Text(item.label, style: const TextStyle(color: _muted)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  _Choice(
                    text: l.dhikrWhoAll,
                    selected: item.everyone && chosen.isEmpty,
                    onSelected: (_) => Navigator.pop(c, DhikrItem(item.label, item.total)),
                  ),
                  for (var n = 1; n < math.min(size, 13); n++)
                    _Choice(
                      key: Key('dhikr-some-$n'),
                      text: l.dhikrWhoSome(n),
                        selected: item.n == n && chosen.isEmpty,
                      onSelected: (_) => Navigator.pop(c, DhikrItem(item.label, item.total, n: n)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(l.dhikrWhoAuto, style: const TextStyle(color: _muted)),
              if (people.length > 1) ...<Widget>[
                const SizedBox(height: 18),
                Text(l.dhikrWhoNames, style: const TextStyle(fontWeight: FontWeight.w700)),
                for (final m in people.entries)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(m.value as String),
                    value: chosen.contains(m.key),
                    onChanged: (v) => redraw(() => v == true ? chosen.add(m.key) : chosen.remove(m.key)),
                  ),
                FilledButton(
                  onPressed: chosen.isEmpty || chosen.length > item.total
                      ? null
                      : () => Navigator.pop(c, DhikrItem(item.label, item.total, people: chosen.toList())),
                  child: Text(l.dhikrOk),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (mounted && picked != null) setState(() => items[index] = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final edit = widget.circle != null;
    final shares = dhikrSplit(items, _ids);
    final missing = _usual.keys.where((k) => !items.any((i) => i.label == k));
    return Scaffold(
      appBar: AppBar(title: Text(edit ? l.dhikrComposeEdit : l.dhikrComposeTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
            children: <Widget>[
              if (!edit) ...<Widget>[
                _Heading(l.dhikrNameAsk),
                TextField(
                  key: const Key('dhikr-name'),
                  controller: name,
                  maxLength: 90,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(hintText: l.dhikrNameHint, counterText: ''),
                ),
              ],
              _Heading(l.dhikrSizeAsk, hint: l.dhikrSizeHint),
              _Panel(
                child: _AmountField(
                  key: const Key('dhikr-size'),
                  value: size,
                  min: math.max(1, people.length),
                  max: 500,
                  steps: true,
                  quick: const <int>[2, 3, 4, 5, 10, 20],
                  label: l.dhikrSizeAsk,
                  onChanged: (v) => setState(() => size = v),
                ),
              ),
              _Heading(l.dhikrWhich, hint: l.dhikrWhichHint),
              for (final (i, item) in items.indexed)
                _Panel(
                  key: ObjectKey(item.label),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(child: _Words(item.label)),
                          IconButton(
                            tooltip: l.dhikrRemove,
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => items.removeAt(i)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _AmountField(
                        value: item.total,
                        quick: _quick,
                        label: l.dhikrTotal,
                        onChanged: (v) => setState(() => items[i] = item.amount(v)),
                      ),
                      const SizedBox(height: 12),
                      if (item.valid)
                        _Division(item.total, shares[i].length)
                      else
                        Text(l.dhikrLimit, textAlign: TextAlign.center, style: const TextStyle(color: NafarColors.danger)),
                      if (size > 1)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            key: Key('dhikr-who-$i'),
                            onPressed: () => _who(i),
                            icon: const Icon(Icons.group_outlined, size: 20),
                            label: Text(
                              item.people != null
                                  ? item.people!.map((u) => people[u]).nonNulls.join(', ')
                                  : (item.n == null ? l.dhikrWhoAll : l.dhikrWhoSome(math.min(item.n!, size))),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final label in missing)
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 18),
                      label: Text(label),
                      onPressed: () => setState(() => items.add(DhikrItem(label, 100))),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(l.dhikrOther),
                    onPressed: _other,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _Footer(
        children: <Widget>[
          if (items.isNotEmpty && items.every((i) => i.valid) && size > 0) ...<Widget>[
            Text(l.dhikrEachPerson, style: const TextStyle(color: _muted, fontSize: 13)),
            const SizedBox(height: 2),
            Text(
              <String>[
                for (final (i, item) in items.indexed)
                  if (item.everyone) '${_range(shares[i].values)} ${item.label}',
              ].join('  +  '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, color: NafarBrand.emerald),
            ),
            const SizedBox(height: 10),
          ],
          FilledButton(
            key: const Key('dhikr-save'),
            onPressed: ready ? _save : null,
            child: Text(items.isEmpty ? l.dhikrPickOne : (edit ? l.dhikrSave : l.dhikrCreateGroup)),
          ),
        ],
      ),
    );
  }

  /// 50, or 33-34 when it does not divide evenly.
  static String _range(Iterable<int> v) {
    final low = v.reduce(math.min), high = v.reduce(math.max);
    return low == high ? _num(low) : '${_num(low)}-${_num(high)}';
  }
}

/// The page's main action, always in reach.
class _Footer extends StatelessWidget {
  const _Footer({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: Colors.white,
      boxShadow: <BoxShadow>[BoxShadow(color: Color(0x1a081a24), blurRadius: 18, offset: Offset(0, -4))],
    ),
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(18, 12, 18, 12),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 584),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );
}
