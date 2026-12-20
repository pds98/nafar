import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Shows a WebRTC stream (the host's camera, or its preview). Sound plays by itself.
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
    _renderer.srcObject = widget.stream;
    if (mounted) setState(() => _ready = true);
  }

  @override
  void didUpdateWidget(RtcStreamView old) {
    super.didUpdateWidget(old);
    if (_ready && old.stream != widget.stream) _renderer.srcObject = widget.stream;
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
