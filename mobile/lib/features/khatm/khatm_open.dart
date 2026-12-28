import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/l10n.dart';
import '../../core/theme/tokens.dart';
import '../mushaf/application/book_controllers.dart';
import '../mushaf/presentation/quran_book_screen.dart';
import 'juz.dart';

/// Opens volume [n] (it turns, its pages lift, light comes out), then the real pages of the juz.
/// [onRead] is told how many pages are read as they turn; true means the juz is finished and
/// answers whether it was saved.
class JuzReader extends ConsumerStatefulWidget {
  const JuzReader({super.key, required this.n, this.from = 0, this.onRead});
  final int n, from;
  final Future<bool> Function(int pages, bool done)? onRead;

  @override
  ConsumerState<JuzReader> createState() => _JuzReaderState();
}

class _JuzReaderState extends ConsumerState<JuzReader> with SingleTickerProviderStateMixin {
  static const _shots = 20;
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2300));
  bool _started = false, _saving = false, _opened = false;
  late int _pages = widget.from;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_begin());
  }

  Future<void> _begin() async {
    if (!MediaQuery.disableAnimationsOf(context)) {
      await Future.wait(<Future<void>>[
        for (var i = 0; i < _shots; i++) precacheImage(AssetImage(_shot(i)), context),
        precacheImage(const AssetImage('assets/images/quran-night.webp'), context),
      ]);
      if (!mounted) return;
      await _c.forward().orCancel.catchError((Object _) {});
    }
    if (mounted) setState(() => _opened = true);
  }

  static String _shot(int i) => 'assets/images/juz/open_${i.toString().padLeft(2, '0')}.webp';

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _turned(int page, int first) {
    final read = page - first; // the pages before this one
    if (read <= _pages) return;
    _pages = read;
    unawaited(widget.onRead?.call(read, false).catchError((Object _) => false));
  }

  Future<void> _finish(int total) async {
    setState(() => _saving = true);
    final ok = await widget.onRead!(total, true);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final index = ref.watch(mushafIndexProvider);
    final i = index.valueOrNull;
    if (i != null) {
      // Loaded while the volume opens, so the words are there when the light fades.
      final p = juzPages(i, widget.n);
      ref.watch(mushafPageProvider((p.first + widget.from).clamp(p.first, p.last)));
    }
    Widget child;
    if (_opened && i != null) {
      final p = juzPages(i, widget.n);
      final total = p.last - p.first + 1;
      child = QuranBookScreen(
        initialPage: p.first + widget.from.clamp(0, total - 1),
        passage: BookPassage(
          title: l.khatmJuz('${widget.n}'),
          first: p.first,
          last: p.last,
          onPage: (page) => _turned(page, p.first),
          footer: widget.onRead == null
              ? null
              : (_) => Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                    child: FilledButton.icon(
                      key: const Key('juz-finish'),
                      style: FilledButton.styleFrom(
                          backgroundColor: NafarBrand.gold,
                          foregroundColor: NafarBrand.navy,
                          minimumSize: const Size(double.infinity, 54)),
                      onPressed: _saving ? null : () => _finish(total),
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(l.khatmFinish(widget.n)),
                    ),
                  ),
        ),
      );
    } else {
      child = Scaffold(
        backgroundColor: const Color(0xFF120D0A),
        body: Stack(fit: StackFit.expand, children: <Widget>[
          Image.asset('assets/images/juz/library.webp', fit: BoxFit.cover, alignment: Alignment.bottomCenter,
              color: const Color(0x99000000), colorBlendMode: BlendMode.srcATop),
          if (_opened)
            Center(
              child: index.hasError
                  ? OutlinedButton(onPressed: () => ref.invalidate(mushafIndexProvider), child: Text(l.retry))
                  : const CircularProgressIndicator(color: NafarBrand.goldLight),
            )
          else
            AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final shot = (_c.value * 1.12 * (_shots - 1)).round().clamp(0, _shots - 1);
                final glow = Curves.easeIn.transform(_c.value);
                return Stack(fit: StackFit.expand, children: <Widget>[
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(radius: .8, colors: <Color>[
                        Color.fromRGBO(255, 214, 140, .42 * glow),
                        const Color(0x00FFD68C),
                      ]),
                    ),
                  ),
                  Center(
                    child: Transform.scale(
                      scale: 1.12 + .30 * Curves.easeInOut.transform(_c.value),
                      child: Image.asset(_shot(shot), gaplessPlayback: true, fit: BoxFit.contain, width: 560),
                    ),
                  ),
                  // The light fills the screen just before the real pages appear.
                  ColoredBox(color: Color.fromRGBO(255, 246, 224, ((_c.value - .84) / .16).clamp(0, 1) * .9)),
                ]);
              },
            ),
          const Align(alignment: AlignmentDirectional.topStart, child: SafeArea(child: BackButton(color: Colors.white))),
        ]),
      );
    }
    return AnimatedSwitcher(duration: const Duration(milliseconds: 500), child: child);
  }
}
