import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/features/talents/data/tus_uploader.dart';

class MemorySource implements UploadSource {
  MemorySource(this.bytes);

  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Future<Uint8List> read(int offset, int length) async =>
      Uint8List.sublistView(bytes, offset, offset + length);
}

/// A server that keeps what it received, and a network that can cut.
class FlakyServer implements TusTransport {
  FlakyServer({
    this.cutOnPatch = const <int>{},
    this.lostAck = const <int>{},
    this.cutOnCreate = 0,
  });

  int cutOnCreate; // first create calls that fail (offline when tapping "send")

  final received = BytesBuilder();
  final Set<int> cutOnPatch; // patch numbers that never reach the server
  final Set<int> lostAck; // patch numbers stored, but whose answer is lost
  int patches = 0;
  int creates = 0;

  @override
  Future<String> create(String submissionId, int length) async {
    creates++;
    if (cutOnCreate-- > 0) {
      throw const ApiException(
          message: 'network', code: 'network_error', isNetworkError: true);
    }
    return '/uploads/u1';
  }

  @override
  Future<int> offset(String url) async => received.length;

  @override
  Future<int> patch(String url, int offset, Uint8List bytes) async {
    patches++;
    if (cutOnPatch.contains(patches)) {
      throw const ApiException(
          message: 'network', code: 'network_error', isNetworkError: true);
    }
    if (offset != received.length) {
      throw const ApiException(
          message: 'offset', statusCode: 409, code: 'offset_mismatch');
    }
    received.add(bytes);
    if (lostAck.contains(patches)) {
      throw const ApiException(
          message: 'network', code: 'network_error', isNetworkError: true);
    }
    return received.length;
  }
}

void main() {
  final data =
      Uint8List.fromList(List<int>.generate(10000, (i) => (i * 7) % 256));

  test('resumes after cuts without sending anything twice', () async {
    // Piece 2 never arrives; piece 4 arrives but its answer is lost.
    final server = FlakyServer(cutOnPatch: <int>{2}, lostAck: <int>{4});
    final progress = <int>[];
    await TusUploader(server, chunkSize: 3000, backoff: (_) => Duration.zero)
        .upload('s1', MemorySource(data),
            onProgress: (sent, _) => progress.add(sent));
    expect(server.received.toBytes(), data); // byte for byte, no duplicate
    expect(progress.last, 10000);
    expect(progress, isNot(contains(greaterThan(10000))));
  });

  test('a fresh start asks the server where it stopped', () async {
    final server = FlakyServer()..received.add(data.sublist(0, 6000));
    await TusUploader(server, chunkSize: 3000, backoff: (_) => Duration.zero)
        .upload('s1', MemorySource(data));
    expect(server.received.toBytes(), data);
    expect(server.patches, 2); // only the missing 4000 bytes travelled
  });

  test('gives up after repeated cuts, keeping what was sent', () async {
    final server =
        FlakyServer(cutOnPatch: <int>{for (var i = 2; i < 50; i++) i});
    await expectLater(
      TusUploader(server,
          chunkSize: 3000,
          maxRetries: 3,
          backoff: (_) => Duration.zero).upload('s1', MemorySource(data)),
      throwsA(isA<ApiException>()
          .having((e) => e.isNetworkError, 'network', isTrue)),
    );
    expect(server.received.length, 3000);
  });

  test('starting offline waits for the network instead of failing', () async {
    final server = FlakyServer(cutOnCreate: 2);
    await TusUploader(server, chunkSize: 3000, backoff: (_) => Duration.zero)
        .upload('s1', MemorySource(data));
    expect(server.received.toBytes(), data);
  });

  test('a closed audition is not retried', () async {
    final server = _ClosedServer();
    await expectLater(
      TusUploader(server, backoff: (_) => Duration.zero)
          .upload('s1', MemorySource(data)),
      throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'not_uploading')),
    );
    expect(server.patches, 1);
  });
}

class _ClosedServer extends FlakyServer {
  @override
  Future<int> patch(String url, int offset, Uint8List bytes) async {
    patches++;
    throw const ApiException(
        message: 'closed', statusCode: 409, code: 'not_uploading');
  }
}
