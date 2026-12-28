import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_exception.dart';
import '../../core/l10n/l10n.dart';
import '../../core/models/json.dart';
import '../../core/router/invitation.dart';

/// Group Quran ('khatm') and group prayer ('prayers') share this door: the link, a first name when
/// the account has none, and nothing else. No community profile.
class CirclesApi {
  CirclesApi(this._dio);
  final Dio _dio;

  Future<T> _run<T>(Future<Response<Object?>> call, T Function(Object? data) parse) async {
    try {
      return parse((await call).data);
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Json>> list(String kind) => _run(_dio.get('/$kind'), asJsonList);
  Future<Json> create(String kind, Json data) => _run(_dio.post('/$kind', data: data), asJson);
  Future<Json> read(String kind, String id) => _run(_dio.get('/$kind/$id'), asJson);
  Future<Json> door(String kind, String id) => _run(_dio.get('/$kind/$id/door'), asJson);
  Future<Json> step(String kind, String id, String action, [Json more = const <String, dynamic>{}]) =>
      _run(_dio.post('/$kind/$id', data: <String, dynamic>{'action': action, ...more}), asJson);
}

final circlesApiProvider = Provider<CirclesApi>((ref) => CirclesApi(ref.watch(dioProvider)));

String circleError(BuildContext context, Object e) {
  final l = context.l10n;
  return switch (e is ApiException ? e.code : null) {
    'closed' || 'full' || 'not_yours' || 'invalid_step' => l.circleChanged,
    'bad_time' => l.pgBadTime,
    'forbidden' => l.circleSuspended,
    _ => l.circleError,
  };
}

void circleNotice(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Runs [go] at once; only when the account has no readable name, asks for a first name and runs it
/// again with it. Null when the person gives up or it failed (they were told).
Future<Json?> withFirstName(BuildContext context, Future<Json> Function(Json me) go) async {
  var me = const <String, dynamic>{};
  while (true) {
    try {
      return await go(me);
    } on Object catch (e) {
      if (!context.mounted) return null;
      if (e is! ApiException || e.code != 'name_needed') {
        circleNotice(context, circleError(context, e));
        return null;
      }
    }
    final l = context.l10n;
    final name = await askLine(context, l.circleFirstName, hint: l.circleFirstNameHint, ok: l.circleContinue);
    if (name == null || !context.mounted) return null;
    me = <String, dynamic>{'me': name};
  }
}

/// One line (or a short message) typed in a sheet. Null when dismissed or left empty.
Future<String?> askLine(BuildContext context, String title,
    {String? hint, String? example, String initial = '', required String ok, int max = 80, int lines = 1}) async {
  var value = initial;
  final typed = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(c).bottom + 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Text(title, style: Theme.of(c).textTheme.titleLarge),
        if (hint != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(hint)),
        const SizedBox(height: 14),
        TextFormField(
          key: const Key('ask-line'),
          autofocus: true,
          initialValue: initial,
          maxLength: max,
          maxLines: lines,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: example, counterText: ''),
          onChanged: (v) => value = v,
          onFieldSubmitted: (v) => Navigator.pop(c, v),
        ),
        const SizedBox(height: 14),
        FilledButton(
          key: const Key('ask-ok'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: () => Navigator.pop(c, value),
          child: Text(ok),
        ),
      ]),
    ),
  );
  final text = typed?.trim() ?? '';
  return text.isEmpty ? null : text;
}

Future<bool> askYes(BuildContext context, String question, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(question),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.l10n.cancel)),
          FilledButton(key: const Key('ask-yes'), onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

/// Loads one circle, or its door when the person is not in yet, and keeps it fresh.
mixin CircleLive<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String get kind;
  String get circleId;
  Json? data, door;
  bool gone = false, failed = false, busy = false;
  int _turn = 0;
  Timer? _timer;

  CirclesApi get api => ref.read(circlesApiProvider);

  @override
  void initState() {
    super.initState();
    unawaited(load());
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => unawaited(load()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (busy || gone || !mounted) return;
    final turn = _turn;
    try {
      final d = await api.read(kind, circleId);
      if (mounted) pendingInvitation = null;
      if (mounted && turn == _turn) {
        setState(() {
          data = d;
          failed = false;
        });
      }
    } on ApiException catch (e) {
      if (!mounted || turn != _turn) return;
      if (e.statusCode != 404 && e.statusCode != 422) {
        setState(() => failed = true);
        return;
      }
      try {
        final d = await api.door(kind, circleId);
        if (mounted) pendingInvitation = null;
        if (mounted && turn == _turn) {
          setState(() {
            data = null;
            door = d;
            failed = false;
          });
        }
      } on ApiException catch (e) {
        if (!mounted) return;
        final lost = e.statusCode == 404 || e.statusCode == 422;
        if (lost) pendingInvitation = null;
        setState(() => lost ? gone = true : failed = true);
      }
    }
  }

  /// One step, then the fresh state. Null when it failed (the person was told).
  Future<Json?> step(String action, [Json more = const <String, dynamic>{}]) async {
    if (busy) return null;
    _turn++;
    setState(() => busy = true);
    try {
      final d = await withFirstName(context, (me) => api.step(kind, circleId, action, <String, dynamic>{...more, ...me}));
      if (mounted && d != null && d['left'] != true) setState(() => data = d);
      return d;
    } finally {
      if (mounted) {
        setState(() => busy = false);
        unawaited(load());
      }
    }
  }

  Widget waiting(BuildContext context) => Center(
        child: gone
            ? Padding(
                padding: const EdgeInsets.all(32),
                child: Text(context.l10n.circleGone,
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)))
            : failed
                ? OutlinedButton(onPressed: load, child: Text(context.l10n.retry))
                : const CircularProgressIndicator(color: Color(0xFFE2C68B)),
      );
}

/// Two letters at most, for a small round seal.
String initials(String name) {
  final w = name.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
  if (w.isEmpty) return '?';
  return (w.first.characters.first + (w.length > 1 ? w.last.characters.first : '')).toUpperCase();
}

/// On a wide screen, the same picture, blurred, fills the room left on each side.
class SoftSides extends StatelessWidget {
  const SoftSides({super.key, required this.image, required this.pictureWidth, required this.child});
  final String image;
  final double pictureWidth;
  final Widget child;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => Stack(fit: StackFit.expand, children: <Widget>[
          if (box.maxWidth > pictureWidth)
            ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28, tileMode: TileMode.clamp),
                child: Image.asset(image, fit: BoxFit.cover),
              ),
            ),
          Center(
            child: SizedBox(
              width: math.min(box.maxWidth, pictureWidth),
              height: box.maxHeight,
              child: box.maxWidth <= pictureWidth
                  ? child
                  : ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => const LinearGradient(
                        colors: <Color>[Colors.transparent, Colors.black, Colors.black, Colors.transparent],
                        stops: <double>[0, .16, .84, 1],
                      ).createShader(r),
                      child: child,
                    ),
            ),
          ),
        ]),
      );
}
