import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

/// The microphone as raw sound (16-bit mono, 16 kHz). Behind an interface so that screens and tests
/// never touch the platform plugin. Nothing is written to a file.
abstract class Microphone {
  /// The sound, piece by piece. Null when the person refused the microphone or there is none.
  Future<Stream<Uint8List>?> open();
  Future<void> close();
  Future<void> dispose();
}

class DeviceMicrophone implements Microphone {
  final AudioRecorder _recorder = AudioRecorder();

  @override
  Future<Stream<Uint8List>?> open() async {
    try {
      if (!await _recorder.hasPermission()) return null;
      return await _recorder.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: true,
        // Voice filters made for calls eat long vowels: they stay off.
        echoCancel: false,
        noiseSuppress: false,
      ));
    } on Object {
      return null;
    }
  }

  @override
  Future<void> close() async {
    try {
      await _recorder.stop();
    } on Object {
      // already closed
    }
  }

  @override
  Future<void> dispose() => _recorder.dispose();
}

final microphoneProvider = Provider.autoDispose<Microphone>((ref) {
  final mic = DeviceMicrophone();
  ref.onDispose(mic.dispose);
  return mic;
});
