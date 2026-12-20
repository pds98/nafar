import 'dart:js_interop';

import 'package:web/web.dart' as web;

List<web.HTMLMediaElement> _live() {
  final out = <web.HTMLMediaElement>[];
  final nodes = web.document.querySelectorAll('audio');
  for (var i = 0; i < nodes.length; i++) {
    final n = nodes.item(i);
    if (n != null && n.isA<web.HTMLMediaElement>()) {
      final a = n as web.HTMLMediaElement;
      if (a.srcObject != null && !a.muted) out.add(a);
    }
  }
  return out;
}

bool pageAudioBlocked() => _live().any((a) => a.paused);

void resumePageAudio() {
  for (final a in _live()) {
    if (a.paused) a.play().toDart.then((_) {}, onError: (Object _) {});
  }
}
