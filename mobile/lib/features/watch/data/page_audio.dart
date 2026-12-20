import 'page_audio_stub.dart' if (dart.library.js_interop) 'page_audio_web.dart' as impl;

/// Live sound in a browser. Safari on iPhone plays a sound only from a tap, and the WebRTC
/// player adds its audio element after the stream arrives, so the first sound can stay silent.
/// [pageAudioBlocked] tells whether a live sound waits for a tap; [resumePageAudio], called from
/// the tap itself, starts it. On a phone app, sound plays by itself: both do nothing.
bool pageAudioBlocked() => impl.pageAudioBlocked();
void resumePageAudio() => impl.resumePageAudio();
