part of 'dhikr.dart';

/// What the dhikr pages share: amounts, the string of people, the way a dhikr is written.

const _velvet = Color(0xff0a2233);
const _muted = Color(0xff5a6b64);

/// 1000 is written 1 000.
String _num(int n) => '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '\u00a0');

/// The usual invocations, in Latin letters as people write them, with their Arabic. Dhikr, not Quranic
/// text: the basmala is left as typed.
const _usual = <String, String?>{
  'Astaghfirullah': learn.Formula.istighfar,
  'La ilaha illallah': learn.Formula.tahlil,
  'Subhanallah': learn.Formula.subhanallah,
  'Alhamdulillah': learn.Formula.alhamdulillah,
  'Allahu akbar': learn.Formula.takbir,
  'Allahumma salli ala Muhammad': learn.Formula.salli,
  'Bismillahir Rahmanir Rahim': null,
};

/// One dhikr to share. [people]: exactly these; else [n] people picked by the app; else everyone.
@immutable
class DhikrItem {
  const DhikrItem(this.label, this.total, {this.n, this.people});
  DhikrItem.of(Map<String, dynamic> m)
    : this(
        m['label'] as String,
        m['total'] as int,
        n: m['n'] as int?,
        people: (m['people'] as List<dynamic>?)?.cast<String>(),
      );
  final String label;
  final int total;
  final int? n;
  final List<String>? people;

  bool get everyone => n == null && people == null;
  bool get valid => total >= 1 && total <= 1000000;
  DhikrItem amount(int value) => DhikrItem(label, value, n: n, people: people);
  Map<String, dynamic> get json => <String, dynamic>{'label': label, 'total': total, 'n': n, 'people': people};
}

/// Each dhikr divided on its own between its people, exactly as the server does it (`split`): the parts
/// add up to the total, differ by one at most, and nobody gets an empty share.
List<Map<String, int>> dhikrSplit(List<DhikrItem> plan, Iterable<String> members) {
  final load = <String, int>{for (final m in members) m: 0};
  // The number of people was just erased, before typing another.
  if (load.isEmpty) return <Map<String, int>>[for (final _ in plan) const <String, int>{}];
  return <Map<String, int>>[
    for (final (row, item) in plan.indexed)
      () {
        var chosen = <String>{...?item.people}.intersection(load.keys.toSet());
        if (chosen.isEmpty) {
          final n = math.min(math.min(item.n ?? load.length, load.length), math.max(1, item.total));
          final order = load.keys.toList();
          final rank = <String, int>{for (final (i, k) in order.indexed) k: i};
          order.sort((a, b) => load[a] != load[b] ? load[a]!.compareTo(load[b]!) : rank[a]!.compareTo(rank[b]!));
          chosen = order.take(n).toSet();
        }
        final ids = load.keys.where(chosen.contains).toList();
        final base = item.total ~/ ids.length, extra = item.total % ids.length;
        final shares = <String, int>{
          for (final (j, id) in ids.indexed) id: base + ((j - row) % ids.length < extra ? 1 : 0),
        };
        shares.forEach((id, v) => load[id] = load[id]! + v);
        return shares;
      }(),
  ];
}

/// "50 chacun", or "1 × 34 et 2 × 33" when it does not divide evenly.
String _each(AppLocalizations l, int total, int n) {
  final base = total ~/ n, extra = total % n;
  return extra == 0
      ? l.dhikrEachDoes(_num(base))
      : l.dhikrUneven(extra, _num(base + 1), n - extra, _num(base));
}

/// The division, written out: 1 000 ÷ 4 = 250 chacun.
class _Division extends StatelessWidget {
  const _Division(this.total, this.n);
  final int total, n;

  @override
  Widget build(BuildContext context) => n < 1 ? const SizedBox.shrink() : Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(color: NafarBrand.sage, borderRadius: BorderRadius.circular(14)),
    child: Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: <Widget>[
        Text('${_num(total)} ÷ $n =', textDirection: TextDirection.ltr, style: const TextStyle(color: _muted, fontSize: 16)),
        Text(
          _each(context.l10n, total, n),
          style: const TextStyle(color: NafarBrand.emerald, fontSize: 19, fontWeight: FontWeight.w800),
        ),
      ],
    ),
  );
}

/// A dhikr's name, with its Arabic above when it is one of the usual ones.
class _Words extends StatelessWidget {
  const _Words(this.label, {this.size = 17});
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: <Widget>[
      if (_usual[label] case final String arabic)
        Text(
          arabic,
          textDirection: TextDirection.rtl,
          style: TextStyle(fontFamily: 'Amiri Quran', fontSize: size + 5, height: 1.7, color: NafarBrand.emerald),
        ),
      Text(label, style: TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: NafarColors.ink, height: 1.25)),
    ],
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: NafarColors.border),
      boxShadow: const <BoxShadow>[BoxShadow(color: Color(0x0f081a24), blurRadius: 18, offset: Offset(0, 6))],
    ),
    child: child,
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.hint});
  final String text;
  final String? hint;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(
            text,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: NafarColors.ink, height: 1.2),
          ),
        ),
        if (hint != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(hint!, style: const TextStyle(color: _muted, height: 1.35)),
        ],
      ],
    ),
  );
}

/// The agate beads on dark velvet, behind a page's title.
class _Velvet extends StatelessWidget {
  const _Velvet({required this.child, this.dim = .25});
  final Widget child;

  /// How much the picture steps back behind the content.
  final double dim;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: _velvet,
    child: Stack(
      children: <Widget>[
        Positioned.fill(
          child: ExcludeSemantics(
            child: Image.asset(
              'assets/nafar/06-chapelet.webp',
              fit: BoxFit.cover,
              alignment: const Alignment(1, -.55),
            ),
          ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  _velvet.withValues(alpha: math.min(1, dim + .2)),
                  _velvet.withValues(alpha: dim),
                  _velvet.withValues(alpha: math.min(1, dim + .5)),
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    ),
  );
}

/// The group as a string of prayer beads: one large bead per person (null: a place still open), and the
/// small beads between them turn to gold as the group advances.
class _Circle extends StatelessWidget {
  const _Circle({required this.names, required this.progress, required this.child, this.done = const <int>{}});
  final List<String?> names;
  final Set<int> done;
  final double progress;
  final Widget child;

  static const _shown = 10;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = math.min(box.maxWidth, 380.0), height = math.min(width * .78, 270.0);
      final extra = names.length - _shown;
      final shown = extra > 1 ? _shown : names.length; // the last one then reads "+n"
      final size = shown <= 5 ? 54.0 : (shown <= 8 ? 46.0 : 40.0);
      final rx = width / 2 - size / 2 - 4, ry = height / 2 - size / 2 - 2;
      Offset at(double turn) {
        final a = -math.pi / 2 + turn * 2 * math.pi;
        return Offset(width / 2 + rx * math.cos(a), height / 2 + ry * math.sin(a));
      }

      return Center(
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned.fill(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: progress.clamp(0, 1).toDouble()),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, __) => CustomPaint(painter: _StringPainter(at, v)),
                ),
              ),
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: size + 14, vertical: size + 6),
                  child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: child)),
                ),
              ),
              for (var i = 0; i < shown; i++)
                Positioned(
                  left: at(i / shown).dx - size / 2,
                  top: at(i / shown).dy - size / 2,
                  child: extra > 1 && i == shown - 1
                      ? _Bead(size: size, text: '+${extra + 1}')
                      : _Bead(size: size, name: names[i], done: done.contains(i)),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _Bead extends StatelessWidget {
  const _Bead({required this.size, this.name, this.text, this.done = false});
  final double size;
  final String? name, text;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final open = name == null && text == null;
    return Semantics(
      label: open ? context.l10n.dhikrAwaited : (name ?? text),
      excludeSemantics: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: open ? const Color(0xff17384a) : null,
              gradient: open
                  ? null
                  : const RadialGradient(
                      center: Alignment(-.4, -.5),
                      radius: 1.05,
                      colors: <Color>[Color(0xff3f9c78), Color(0xff0f5c47), Color(0xff052d25)],
                    ),
              border: Border.all(
                color: open ? const Color(0x88dce9e1) : (done ? NafarBrand.goldLight : NafarBrand.gold),
                width: done ? 3 : 1.6,
              ),
              boxShadow: const <BoxShadow>[BoxShadow(color: Color(0x88000000), blurRadius: 10, offset: Offset(2, 5))],
            ),
            child: open
                ? Icon(Icons.person_add_alt, size: size * .4, color: const Color(0xccdce9e1))
                : Text(
                    text ?? initialsOf(name!),
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: size * .33, fontWeight: FontWeight.w800, color: NafarBrand.ivory),
                  ),
          ),
          if (done)
            PositionedDirectional(
              end: -3,
              bottom: -3,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(color: NafarBrand.goldLight, shape: BoxShape.circle),
                child: Icon(Icons.check, size: size * .28, color: NafarBrand.emerald),
              ),
            ),
        ],
      ),
    );
  }
}

class _StringPainter extends CustomPainter {
  _StringPainter(this.at, this.progress);
  final Offset Function(double turn) at;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const beads = 54;
    final string = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i <= 90; i++) {
      string.lineTo(at(i / 90).dx, at(i / 90).dy);
    }
    canvas.drawPath(
      string,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0x99c9a45c),
    );
    for (var i = 0; i < beads; i++) {
      final gold = progress > 0 && i / beads < progress;
      final r = gold ? 5.6 : 4.8;
      final c = at(i / beads);
      canvas.drawCircle(c + const Offset(1.5, 3), r, Paint()..color = const Color(0x55000000));
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-.4, -.5),
            radius: 1,
            colors: gold
                ? const <Color>[Color(0xfffff1cf), Color(0xffe2c68b), Color(0xff94702b)]
                : const <Color>[Color(0xff8fcfb4), Color(0xff2f7d62), Color(0xff0d4335)],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
  }

  @override
  bool shouldRepaint(_StringPainter old) => true;
}

/// A whole number to choose: quick values, or typed.
class _AmountField extends StatefulWidget {
  const _AmountField({
    required this.value,
    required this.quick,
    required this.onChanged,
    required this.label,
    super.key,
    this.steps = false,
    this.min = 1,
    this.max = 1000000,
  });
  final int value, min, max;
  final List<int> quick;
  final ValueChanged<int> onChanged;
  final String label;

  /// With − and + around the number.
  final bool steps;

  @override
  State<_AmountField> createState() => _AmountFieldState();
}

class _AmountFieldState extends State<_AmountField> {
  late final field = TextEditingController(text: '${widget.value}');

  void _set(int v) {
    final value = v.clamp(widget.min, widget.max);
    field.text = '$value';
    widget.onChanged(value);
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final input = SizedBox(
      width: widget.steps ? 96 : 118,
      child: Semantics(
        label: widget.label,
        child: TextField(
          controller: field,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter('${widget.max}'.length),
          ],
          style: TextStyle(
            fontSize: widget.steps ? 34 : 22,
            fontWeight: FontWeight.w800,
            color: NafarBrand.emerald,
            height: 1.1,
          ),
          decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 10)),
          onChanged: (v) => widget.onChanged(int.tryParse(v) ?? 0),
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
        ),
      ),
    );
    return Column(
      children: <Widget>[
        if (widget.steps)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              IconButton.filledTonal(
                key: const Key('dhikr-fewer'),
                tooltip: l.dhikrFewer,
                onPressed: widget.value <= widget.min ? null : () => _set(widget.value - 1),
                icon: const Icon(Icons.remove),
              ),
              const SizedBox(width: 16),
              input,
              const SizedBox(width: 16),
              IconButton.filledTonal(
                key: const Key('dhikr-more'),
                tooltip: l.dhikrMore,
                onPressed: widget.value >= widget.max ? null : () => _set(widget.value + 1),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        if (widget.steps) const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final q in widget.quick)
              if (q >= widget.min)
                _Choice(
                  text: _num(q),
                  selected: widget.value == q,
                  onSelected: (_) => _set(q),
                ),
            if (!widget.steps) input,
          ],
        ),
      ],
    );
  }
}

/// A value to pick; the chosen one stands out.
class _Choice extends StatelessWidget {
  const _Choice({required this.text, required this.selected, required this.onSelected, super.key});
  final String text;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(text, style: TextStyle(color: selected ? NafarBrand.ivory : NafarBrand.emerald)),
    showCheckmark: false,
    selected: selected,
    selectedColor: NafarBrand.emerald,
    onSelected: onSelected,
  );
}

/// Counting alone: which dhikr, how many times.
Future<DhikrItem?> _pickAlone(BuildContext context) {
  final l = context.l10n;
  var item = DhikrItem(_usual.keys.first, 100);
  return showModalBottomSheet<DhikrItem>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, redraw) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(c).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Center(child: _Words(item.label, size: 21)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: <Widget>[
                for (final label in <String>{..._usual.keys, item.label})
                  _Choice(
                    text: label,
                      selected: item.label == label,
                    onSelected: (_) => redraw(() => item = DhikrItem(label, item.total)),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(l.dhikrOther),
                  onPressed: () async {
                    final typed = await _prompt(c, l.dhikrInvocation, limit: 140);
                    if (c.mounted && typed != null && typed.isNotEmpty) {
                      redraw(() => item = DhikrItem(typed, item.total));
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(l.dhikrTotal, textAlign: TextAlign.center, style: const TextStyle(color: _muted)),
            const SizedBox(height: 8),
            _AmountField(
              value: item.total,
              quick: const <int>[33, 100, 200, 500, 1000],
              label: l.dhikrTotal,
              onChanged: (v) => redraw(() => item = item.amount(v)),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: item.valid ? () => Navigator.pop(c, item) : null, child: Text(l.dhikrStart)),
          ],
        ),
      ),
    ),
  );
}
