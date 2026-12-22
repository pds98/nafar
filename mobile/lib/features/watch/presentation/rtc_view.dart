import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Shows a WebRTC stream (the host's camera, or its preview): the picture only. On a phone the sound
/// plays by itself; on the web it comes from [RtcSound], once, whatever number of pictures is shown.
class RtcStreamView extends StatefulWidget {
  const RtcStreamView(this.stream, {super.key, this.mirror = false});
  final MediaStream stream;
  final bool mirror;

  @override
  State<RtcStreamView> createState() => _RtcStreamViewState();
}

class _RtcStreamViewState extends State<RtcStreamView> {
  final _renderer = RTCVideoRenderer();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    await _renderer.initialize();
    if (!mounted) return;
    _show();
    setState(() => _ready = true);
  }

  void _show() {
    _renderer.srcObject = widget.stream;
    if (kIsWeb) _renderer.muted = true;
  }

  @override
  void didUpdateWidget(RtcStreamView old) {
    super.didUpdateWidget(old);
    if (_ready && old.stream != widget.stream) _show();
  }

  @override
  void dispose() {
    _renderer.srcObject = null;
    unawaited(_renderer.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ready
      ? RTCVideoView(_renderer,
          mirror: widget.mirror, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
      : const SizedBox.expand();
}

/// Plays the sound of a remote stream on the web, where a stream is silent unless an element of the
/// page plays it. On a phone WebRTC plays it by itself: nothing to do.
class RtcSound extends StatefulWidget {
  const RtcSound(this.stream, {super.key});
  final MediaStream stream;

  @override
  State<RtcSound> createState() => _RtcSoundState();
}

class _RtcSoundState extends State<RtcSound> {
  RTCVideoRenderer? _renderer;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) unawaited(_init());
  }

  Future<void> _init() async {
    final r = RTCVideoRenderer();
    await r.initialize();
    if (!mounted) {
      await r.dispose();
      return;
    }
    r.srcObject = widget.stream;
    _renderer = r;
  }

  @override
  void didUpdateWidget(RtcSound old) {
    super.didUpdateWidget(old);
    if (old.stream != widget.stream) _renderer?.srcObject = widget.stream;
  }

  @override
  void dispose() {
    final r = _renderer;
    if (r != null) {
      r.srcObject = null;
      unawaited(r.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
