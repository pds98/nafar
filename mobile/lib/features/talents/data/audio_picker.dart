import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tus_uploader.dart';

/// A file on the device, read piece by piece.
class FileUploadSource implements UploadSource {
  FileUploadSource(this.path) : length = File(path).lengthSync();

  final String path;

  @override
  final int length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final f = await File(path).open();
    try {
      await f.setPosition(offset);
      return await f.read(length);
    } finally {
      await f.close();
    }
  }
}

/// A file already in memory. Used by the web version, where the browser gives
/// the bytes of the chosen file but no path on disk.
class BytesUploadSource implements UploadSource {
  BytesUploadSource(this.bytes);

  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final end = (offset + length).clamp(0, bytes.length);
    return Uint8List.sublistView(bytes, offset, end);
  }
}

/// Lets the person choose a recording (audio files only). Null if cancelled.
typedef AudioPicker = Future<UploadSource?> Function();

final audioPickerProvider = Provider<AudioPicker>((ref) => () async {
      final result = await FilePicker.pickFiles(type: FileType.audio, withData: kIsWeb);
      if (kIsWeb) {
        final bytes = result?.files.single.bytes;
        return bytes == null ? null : BytesUploadSource(bytes);
      }
      final path = result?.files.single.path;
      return path == null ? null : FileUploadSource(path);
    });
