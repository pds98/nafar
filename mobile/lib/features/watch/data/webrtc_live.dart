import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Live recitals sent from the host's phone: WebRTC with the WHIP (publish) and WHEP (play)
/// standards. The provider gives a WHIP address to the host only; people with a place get the
/// WHEP address. Behind interfaces so screens and tests never touch the camera.

// No third-party STUN server: the NAFAR live server has a public address and answers on its
// own UDP port (MediaMTX, see deploy/staging/mediamtx.yml), so the phone's own candidates suffice.
const _ice = <String, dynamic>{
  'iceServers': <Map<String, dynamic>>[],
  'bundlePolicy': 'max-bundle',
  'sdpSemantics': 'unified-plan',
};

/// Sends an SDP offer to a WHIP/WHEP endpoint; returns the answer and the session resource URL.
Future<({String answer, Uri? resource})> exchangeSdp(Dio http, Uri endpoint, String offer) async {
  final res = await http.postUri<String>(
    endpoint,
    data: offer,
    options: Options(
      contentType: 'application/sdp',
      responseType: ResponseType.plain,
      headers: <String, String>{'Accept': 'application/sdp'},
    ),
  );
  final location = res.headers.value('location');
  return (answer: res.data ?? '', resource: location == null ? null : endpoint.resolve(location));
}

Future<void> _gathered(RTCPeerConnection pc) async {
  // Non-trickle: wait for the candidates (at most 3 s), the server accepts them all at once.
  final until = DateTime.now().add(const Duration(seconds: 3));
  while (pc.iceGatheringState != RTCIceGatheringState.RTCIceGatheringStateComplete &&
      DateTime.now().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

abstract class WhipPublisher {
  /// The local camera (or nothing when sound only), for the host's preview.
  MediaStream? get preview;
  Stream<Object> get errors;

  /// Opens the microphone, and the camera unless [camera] is false (sound only).
  Future<void> open({required bool camera});

  /// Starts sending to [whipUrl], and completes once the server really receives it. Called again
  /// after a network cut, it sends the same camera anew. Null: simulation (the preview only,
  /// nobody receives it).
  Future<void> publish(String? whipUrl);
  Future<void> setMicMuted(bool muted);
  Future<void> stop();
}

abstract class WhepViewer {
  MediaStream? get remote;
  Stream<Object> get errors;
  Future<void> play(String whepUrl);
  Future<void> stop();
}

class WebrtcWhipPublisher implements WhipPublisher {
  WebrtcWhipPublisher([Dio? http]) : _http = http ?? Dio();

  final Dio _http;
  final _errors = StreamController<Object>.broadcast();
  MediaStream? _local;
  RTCPeerConnection? _pc;
  Uri? _resource;

  @override
  MediaStream? get preview => _local;

  @override
  Stream<Object> get errors => _errors.stream;

  @override
  Future<void> open({required bool camera}) async {
    await _closeLocal();
    _local = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
      'audio': <String, dynamic>{'echoCancellation': true, 'noiseSuppression': false, 'autoGainControl': true},
      'video': camera
          ? <String, dynamic>{'facingMode': 'user', 'width': 1280, 'height': 720, 'frameRate': 30}
          : false,
    });
  }

  @override
  Future<void> publish(String? whipUrl) async {
    final local = _local;
    if (local == null) throw StateError('open() first');
    if (whipUrl == null) return; // simulation: preview only
    await _hangUp();
    final pc = await createPeerConnection(_ice);
    _pc = pc;
    final connected = Completer<void>();
    pc.onConnectionState = (s) {
      if (_pc != pc) return;
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected && !connected.isCompleted) {
        connected.complete();
      } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed && connected.isCompleted) {
        _errors.add(StateError('connection failed'));
      }
    };
    for (final t in local.getTracks()) {
      await pc.addTransceiver(
        track: t,
        kind: t.kind == 'video' ? RTCRtpMediaType.RTCRtpMediaTypeVideo : RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly, streams: <MediaStream>[local]),
      );
    }
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _gathered(pc);
    final sdp = (await pc.getLocalDescription())?.sdp ?? offer.sdp ?? '';
    final out = await exchangeSdp(_http, Uri.parse(whipUrl), sdp);
    _resource = out.resource;
    await pc.setRemoteDescription(RTCSessionDescription(out.answer, 'answer'));
    // Without this, a phone whose network blocks the live looks on air while nobody receives it.
    await connected.future.timeout(connectWithin, onTimeout: () => throw StateError('no route to the live server'));
  }

  static const connectWithin = Duration(seconds: 15);

  @override
  Future<void> setMicMuted(bool muted) async {
    for (final t in _local?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !muted;
    }
  }

  Future<void> _closeLocal() async {
    for (final t in _local?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _local?.dispose();
    _local = null;
  }

  /// Ends the connection; the camera and microphone stay open.
  Future<void> _hangUp() async {
    final res = _resource;
    _resource = null;
    if (res != null) {
      unawaited(_http.deleteUri<void>(res).then((_) {}, onError: (Object _) {}));
    }
    final pc = _pc;
    _pc = null;
    await pc?.close();
  }

  @override
  Future<void> stop() async {
    await _hangUp();
    await _closeLocal();
  }
}

class WebrtcWhepViewer implements WhepViewer {
  WebrtcWhepViewer([Dio? http]) : _http = http ?? Dio();

  final Dio _http;
  final _errors = StreamController<Object>.broadcast();
  RTCPeerConnection? _pc;
  MediaStream? _remote;
  Uri? _resource;

  @override
  MediaStream? get remote => _remote;

  @override
  Stream<Object> get errors => _errors.stream;

  @override
  Future<void> play(String whepUrl) async {
    await stop();
    final pc = await createPeerConnection(_ice);
    _pc = pc;
    final ready = Completer<void>();
    pc.onTrack = (e) {
      if (e.streams.isNotEmpty) _remote = e.streams.first;
      if (!ready.isCompleted) ready.complete();
    };
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _errors.add(StateError('connection lost'));
      }
    };
    for (final kind in <RTCRtpMediaType>[RTCRtpMediaType.RTCRtpMediaTypeAudio, RTCRtpMediaType.RTCRtpMediaTypeVideo]) {
      await pc.addTransceiver(kind: kind, init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly));
    }
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _gathered(pc);
    final sdp = (await pc.getLocalDescription())?.sdp ?? offer.sdp ?? '';
    final out = await exchangeSdp(_http, Uri.parse(whepUrl), sdp);
    _resource = out.resource;
    await pc.setRemoteDescription(RTCSessionDescription(out.answer, 'answer'));
    await ready.future.timeout(const Duration(seconds: 10), onTimeout: () {});
  }

  @override
  Future<void> stop() async {
    final res = _resource;
    _resource = null;
    if (res != null) {
      unawaited(_http.deleteUri<void>(res).then((_) {}, onError: (Object _) {}));
    }
    await _pc?.close();
    _pc = null;
    _remote = null;
  }
}

/// One sender per phone, kept while the app runs: leaving the control room or the stage never
/// cuts the live. It stops only from Stop, the end of the recital, or leaving the stage.
final whipPublisherProvider = Provider<WhipPublisher>((ref) {
  final p = WebrtcWhipPublisher();
  ref.onDispose(p.stop);
  return p;
});

final whepViewerProvider = Provider.autoDispose<WhepViewer>((ref) {
  final v = WebrtcWhepViewer();
  ref.onDispose(v.stop);
  return v;
});

/// One player per guest on stage (by their stage request), while their tile is shown.
final guestViewerProvider = Provider.autoDispose.family<WhepViewer, String>((ref, speakerId) {
  final v = WebrtcWhepViewer();
  ref.onDispose(v.stop);
  return v;
});
