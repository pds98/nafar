import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;

import '../../../core/models/watch.dart';
import '../data/webrtc_live.dart';
import 'watch_controllers.dart';

/// Plays one guest on stage (their own WebRTC stream) and tries again while they are not sending
/// yet, or after a network cut. The state is what they send, null until it arrives.
///
/// It belongs to no screen: the full-screen live, the control room and the sound that goes on
/// everywhere (LiveKeeper) share the same player, so changing screens never cuts a guest.
class GuestPlayer extends StateNotifier<MediaStream?> {
  GuestPlayer(this._viewer) : super(null) {
    _errors = _viewer.errors.listen((_) => _later());
  }

  static const retryEvery = Duration(seconds: 3);

  final WhepViewer _viewer;
  late final StreamSubscription<Object> _errors;
  Timer? _retry;
  String? _url;
  bool _muted = false;
  bool _connected = false; // connecting or playing

  /// The guest as the server last described them (null: no longer on stage).
  void follow(Speaker? guest) {
    _url = guest?.whepUrl;
    _muted = guest?.muted ?? false;
    _applyMute();
    if (_url != null && !_connected) unawaited(_connect());
  }

  /// The host turned the guest's microphone off: nobody hears them.
  void _applyMute() {
    for (final t in _viewer.remote?.getAudioTracks() ?? const []) {
      t.enabled = !_muted;
    }
  }

  void _later() {
    if (!mounted) return;
    _connected = false;
    _retry?.cancel();
    _retry = Timer(retryEvery, () => unawaited(_connect()));
  }

  Future<void> _connect() async {
    final url = _url;
    if (url == null || !mounted || _connected) return;
    _retry?.cancel();
    _connected = true;
    try {
      await _viewer.play(url);
    } on Object {
      _later(); // not sending yet
      return;
    }
    if (!mounted) return;
    _applyMute();
    state = _viewer.remote;
    if (_viewer.remote == null) _later();
  }

  @override
  void dispose() {
    _retry?.cancel();
    unawaited(_errors.cancel());
    super.dispose();
  }
}

typedef GuestKey = ({String recitalId, String speakerId});

final guestPlayerProvider =
    StateNotifierProvider.autoDispose.family<GuestPlayer, MediaStream?, GuestKey>((ref, key) {
  final player = GuestPlayer(ref.watch(guestViewerProvider(key.speakerId)));
  ref.listen<RecitalViewState>(
    recitalControllerProvider(key.recitalId),
    (_, s) => player.follow(s.onStage.where((x) => x.id == key.speakerId).firstOrNull),
    fireImmediately: true,
  );
  return player;
});
