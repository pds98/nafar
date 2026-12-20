import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Speech on the phone itself: speech-to-text for the question, the phone's own voice for the
/// answer (never used for Quranic recitation). Wolof has no phone voice yet: French is used.
abstract class VoiceIO {
  /// Starts listening; [onText] gets the words so far, [onDone] when the person stops. False if no mic.
  Future<bool> listen(String lang, {required void Function(String text) onText, required void Function() onDone});
  Future<void> stopListening();
  Future<void> speak(String text, String lang);
  Future<void> stopSpeaking();
}

String _locale(String lang) => switch (lang) {
      'en' => 'en-US',
      'ar' => 'ar-SA',
      _ => 'fr-FR',
    };

class DeviceVoice implements VoiceIO {
  final _stt = SpeechToText();
  final _tts = FlutterTts();
  bool? _ready;

  @override
  Future<bool> listen(String lang,
      {required void Function(String text) onText, required void Function() onDone}) async {
    try {
      _ready ??= await _stt.initialize(onStatus: (s) {
        if (s == 'done' || s == 'notListening') onDone();
      }, onError: (_) => onDone());
      if (_ready != true) return false;
      await _stt.listen(
        onResult: (r) => onText(r.recognizedWords),
        listenOptions: SpeechListenOptions(partialResults: true, localeId: _locale(lang).replaceAll('-', '_')),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopListening() async {
    try {
      await _stt.stop();
    } catch (_) {}
  }

  @override
  Future<void> speak(String text, String lang) async {
    try {
      await _tts.setLanguage(_locale(lang));
      await _tts.setSpeechRate(0.48);
      await _tts.speak(text);
    } catch (_) {}
  }

  @override
  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

final voiceProvider = Provider<VoiceIO>((_) => DeviceVoice());
