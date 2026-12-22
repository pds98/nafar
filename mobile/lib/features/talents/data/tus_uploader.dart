import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

/// The file being sent, read piece by piece (never loaded whole in memory).
abstract class UploadSource {
  int get length;
  Future<Uint8List> read(int offset, int length);
}

/// Wire side of tus 1.0.0 (creation + core). Kept apart so the resume logic
/// can be tested without a server.
abstract class TusTransport {
  /// Creates (or finds again) the upload; returns its URL.
  Future<String> create(String submissionId, int length);

  /// Bytes the server already holds.
  Future<int> offset(String url);

  /// Sends one piece; returns the new offset.
  Future<int> patch(String url, int offset, Uint8List bytes);
}

class DioTusTransport implements TusTransport {
  DioTusTransport(this._dio);

  final Dio _dio;
  static const _tus = <String, String>{'Tus-Resumable': '1.0.0'};

  @override
  Future<String> create(String submissionId, int length) async {
    final res = await _dio.post<Object?>(
      '/talent/submissions/${Uri.encodeComponent(submissionId)}/upload',
      options: Options(headers: <String, Object>{
        ..._tus,
        'Upload-Length': '$length',
      }),
    );
    final location = res.headers.value('location');
    if (location == null) throw const ApiException(message: 'no location');
    return location;
  }

  @override
  Future<int> offset(String url) async {
    final res = await _dio.head<Object?>(url, options: Options(headers: _tus));
    return int.parse(res.headers.value('upload-offset') ?? '0');
  }

  @override
  Future<int> patch(String url, int offset, Uint8List bytes) async {
    final res = await _dio.patch<Object?>(
      url,
      data: Stream<List<int>>.value(bytes),
      options: Options(
        headers: <String, Object>{
          ..._tus,
          'Upload-Offset': '$offset',
          Headers.contentLengthHeader: bytes.length,
        },
        contentType: 'application/offset+octet-stream',
        sendTimeout: const Duration(seconds: 60),
      ),
    );
    // No header (hidden by a browser or a proxy): the piece was accepted, so it is all there.
    return int.parse(res.headers.value('upload-offset') ?? '${offset + bytes.length}');
  }
}

/// Sends an audition in pieces and resumes after every network cut: it asks
/// the server where it stopped and goes on from there. Nothing is sent twice.
class TusUploader {
  TusUploader(
    this._transport, {
    this.chunkSize = 256 * 1024, // small pieces: a 3G cut loses little
    this.maxRetries = 8,
    Duration Function(int attempt)? backoff,
  }) : _backoff = backoff ??
            ((a) => Duration(seconds: a < 5 ? 1 << a : 30)); // 1,2,4,8,16,30…

  final TusTransport _transport;
  final int chunkSize;
  final int maxRetries;
  final Duration Function(int attempt) _backoff;
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  /// Uploads [source]; [onProgress] gets (sent, total). Throws the last error
  /// once [maxRetries] consecutive attempts failed (the app offers "resume").
  Future<void> upload(
    String submissionId,
    UploadSource source, {
    void Function(int sent, int total)? onProgress,
  }) async {
    _cancelled = false;
    final total = source.length;
    String? url;
    var offset = 0;
    var needOffset = true;
    var failures = 0;
    while (!_cancelled) {
      try {
        url ??= await _transport.create(submissionId, total);
        if (needOffset) {
          offset = await _transport.offset(url); // where the server stopped
          needOffset = false;
          onProgress?.call(offset, total);
        }
        if (offset >= total) return;
        final n = (total - offset) < chunkSize ? total - offset : chunkSize;
        final bytes = await source.read(offset, n);
        offset = await _transport.patch(url, offset, bytes);
        failures = 0;
        onProgress?.call(offset, total);
      } on Object catch (e) {
        final api = ApiException.from(e);
        // A cut, a server hiccup, or a piece that got through after all
        // (409 offset_mismatch). Anything else will not heal by retrying.
        final retryable = api.isNetworkError ||
            (api.statusCode == 409 && api.code == 'offset_mismatch') ||
            (api.statusCode ?? 0) >= 500;
        if (!retryable || ++failures > maxRetries) throw api;
        await Future<void>.delayed(_backoff(failures));
        needOffset = true;
      }
    }
  }
}
