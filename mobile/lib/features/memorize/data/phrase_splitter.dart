import 'dart:math' as math;
import 'dart:typed_data';

/// One phrase of a recitation: from one pause to the next.
class Phrase {
  const Phrase(this.pcm, {this.cut = false, this.resumed = false});

  /// 16-bit little-endian mono sound at 16 kHz.
  final Uint8List pcm;

  /// Cut because it was long, not at a pause: its last word comes again in the next phrase.
  final bool cut;
  final bool resumed;
}

/// Cuts the microphone's sound at the reciter's own pauses, so that each phrase can be checked while
/// they go on. The background noise is followed all along: a pause is what comes back down to it.
class PhraseSplitter {
  PhraseSplitter({this.pause = 0.5, this.longest = 12, this.shortest = 0.35});

  static const rate = 16000;
  static const _frame = rate ~/ 50; // 20 ms

  /// Seconds of silence that end a phrase, longest phrase, and shortest sound worth checking.
  final double pause;
  final double longest;
  final double shortest;

  final _pending = BytesBuilder(copy: true);
  final List<Uint8List> _frames = <Uint8List>[];
  final List<double> _levels = <double>[];
  double _floor = 0.003;
  int _voiced = 0;
  int _silent = 0;
  bool _resumed = false;

  /// How loud the last sound was, 0 to 1 (for the microphone's halo).
  double level = 0;

  List<Phrase> add(Uint8List pcm) {
    _pending.add(pcm);
    final out = <Phrase>[];
    if (_pending.length < _frame * 2) return out;
    final all = _pending.takeBytes();
    var at = 0;
    for (; at + _frame * 2 <= all.length; at += _frame * 2) {
      final p = _push(Uint8List.sublistView(all, at, at + _frame * 2));
      if (p != null) out.add(p);
    }
    if (at < all.length) _pending.add(Uint8List.sublistView(all, at));
    return out;
  }

  /// What was being said when the reciter ends the lesson.
  Phrase? flush() {
    final p = _voiced * 0.02 >= shortest ? _take(_frames.length) : null;
    _reset();
    return p;
  }

  Phrase? _push(Uint8List frame) {
    final data = ByteData.sublistView(frame);
    var sum = 0.0;
    for (var i = 0; i < _frame; i++) {
      final s = data.getInt16(i * 2, Endian.little) / 32768;
      sum += s * s;
    }
    final rms = math.sqrt(sum / _frame);
    level = (rms * 6).clamp(0, 1);
    final voiced = rms > math.max(_floor * 3, 0.006);
    // the floor goes down at once and comes up slowly, slower still while someone is reciting
    _floor = rms < _floor ? math.max(rms, 0.0005) : _floor * (voiced ? 1.001 : 1.01);
    _frames.add(Uint8List.fromList(frame));
    _levels.add(rms);
    if (voiced) {
      _voiced++;
      _silent = 0;
    } else {
      _silent++;
    }
    if (_voiced == 0) {
      // only silence so far: keep a short lead-in, so that the first sound is whole
      while (_frames.length > 15) {
        _frames.removeAt(0);
        _levels.removeAt(0);
      }
      return null;
    }
    if (_silent * 0.02 >= pause) {
      final enough = _voiced * 0.02 >= shortest;
      final p = enough ? _take(_frames.length) : null;
      _reset();
      return p;
    }
    if (_frames.length * 0.02 >= longest) return _cutLong();
    return null;
  }

  /// No pause for a long time: cut at the quietest moment of the last part, and start the next phrase
  /// a little before, so that no word is lost.
  Phrase _cutLong() {
    final from = (_frames.length * 0.6).round();
    var best = from, bestLevel = double.infinity;
    for (var i = from; i < _frames.length - 5; i++) {
      var l = 0.0;
      for (var k = -3; k <= 3; k++) {
        l += _levels[i + k];
      }
      if (l < bestLevel) {
        bestLevel = l;
        best = i;
      }
    }
    final p = _take(best, cut: true);
    final keep = math.max(0, best - 100); // 2 s before the cut
    final frames = _frames.sublist(keep), levels = _levels.sublist(keep);
    _reset();
    _frames.addAll(frames);
    _levels.addAll(levels);
    _voiced = frames.length;
    _resumed = true;
    return p;
  }

  Phrase _take(int end, {bool cut = false}) {
    final b = BytesBuilder(copy: false);
    for (final f in _frames.take(end)) {
      b.add(f);
    }
    return Phrase(b.takeBytes(), cut: cut, resumed: _resumed);
  }

  void _reset() {
    _frames.clear();
    _levels.clear();
    _voiced = 0;
    _silent = 0;
    _resumed = false;
  }
}
