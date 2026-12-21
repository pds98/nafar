import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'offline_files.dart';

/// Keeps every Quran text the person reads (verified text, translations, pages, reciters), and
/// answers from that copy when there is no network. Only these public, unchanging texts.
class OfflineTextInterceptor extends Interceptor {
  OfflineTextInterceptor(this._files);

  final OfflineFiles _files;

  static const _paths = <String>['/quran/', '/academy/surahs'];

  static bool kept(RequestOptions o) => o.method == 'GET' && _paths.any((p) => o.uri.path.contains(p));

  /// The key of a text: its path and query, whatever the server address.
  static String keyOf(Uri uri) => 'api:${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    final o = response.requestOptions;
    if (kept(o) && response.statusCode == 200 && response.data != null) {
      unawaited(_files.saveText(keyOf(o.uri), jsonEncode(response.data)).catchError((Object _) {}));
    }
    handler.next(response);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final o = err.requestOptions;
    final offline = err.response == null; // no answer at all: no network, timeout
    if (kept(o) && offline) {
      final text = await _files.readText(keyOf(o.uri)).catchError((Object _) => null);
      if (text != null) {
        return handler.resolve(Response<dynamic>(
          requestOptions: o,
          statusCode: 200,
          data: jsonDecode(text),
          extra: <String, dynamic>{'offline': true},
        ));
      }
    }
    handler.next(err);
  }
}
