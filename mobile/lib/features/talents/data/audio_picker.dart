import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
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

/// Lets the person choose a recording (audio files only). Null if cancelled.
typedef AudioPicker = Future<UploadSource?> Function();

final audioPickerProvider = Provider<AudioPicker>((ref) => () async {
      final result = await FilePicker.pickFiles(type: FileType.audio);
      final path = result?.files.single.path;
      return path == null ? null : FileUploadSource(path);
    });
