import 'package:flutter/gestures.dart' show DragStartBehavior;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/models/watch.dart' show Person, initialsOf;
import '../../../core/router/invitation.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../mushaf/data/mushaf_repository.dart';
import '../../watch/presentation/share_invite.dart';
import '../application/solo_beads.dart';
import '../data/learn_models.dart' as learn show Formula;

import 'buzz_stub.dart' if (dart.library.js_interop) 'buzz_web.dart';

part 'dhikr_board.dart';
part 'dhikr_compose.dart';
part 'dhikr_look.dart';
part 'reading.dart';

typedef _Map = Map<String, dynamic>;
const _green = Color(0xff094934);

String _state(AppLocalizations l, Object? phase) => switch (phase) {
  'waiting' => l.dhikrWaiting,
  'active' => l.dhikrActive,
  _ => l.dhikrClosed,
};

void _notice(BuildContext context, Object e) {
  final message = e is DioException && e.response != null ? ApiException.from(e) : null;
  final l = context.l10n;
  // The server explains a refused step in French only.
  final french = Localizations.localeOf(context).languageCode == 'fr';
  final text = switch (message?.code) {
    'invalid_step' => french ? message!.message : l.dhikrErrStep,
    _ => l.dhikrErrAction,
  };
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<String?> _prompt(BuildContext context, String label, {int limit = 90, String initial = ''}) async {
  var value = initial;
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(label),
      content: TextFormField(
        autofocus: true,
        initialValue: initial,
        maxLength: limit,
        maxLines: limit > 100 ? 4 : 1,
        onChanged: (v) => value = v,
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(c), child: Text(context.l10n.cancel)),
        FilledButton(onPressed: () => Navigator.pop(c, value.trim()), child: Text(context.l10n.dhikrOk)),
      ],
    ),
  );
}

/// Creates or joins a group. No profile is asked: an account made with a phone may simply have no name
/// yet, and only then is a first name asked, once. Null when the person gives up.
Future<_Map?> _named(BuildContext context, Dio dio, String path, _Map data) async {
  try {
    return (await dio.post<_Map>(path, data: data)).data;
  } on DioException catch (e) {
    if (e.response == null || ApiException.from(e).code != 'name_needed' || !context.mounted) rethrow;
    final name = await _prompt(context, context.l10n.dhikrFirstName, limit: 80);
    if (name == null || name.isEmpty) return null;
    return (await dio.post<_Map>(path, data: <String, dynamic>{...data, 'my_name': name})).data;
  }
}

Future<void> openDhikrCircle(BuildContext context, String id) async {
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DhikrCircleScreen(id)));
}

/// Yes or no. True only when confirmed.
Future<bool> _confirm(BuildContext context, String question, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(question),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

final _code = RegExp(r'[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}');

class DhikrScreen extends ConsumerStatefulWidget {
  const DhikrScreen({super.key, this.quran = false});
  final bool quran;
  @override
  ConsumerState<DhikrScreen> createState() => _DhikrScreenState();
}

class _DhikrScreenState extends ConsumerState<DhikrScreen> {
  List<_Map> groups = <_Map>[];
  bool loading = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_list());
  }

  Future<void> _list() async {
    try {
      final result = await ref.read(dioProvider).get<List<dynamic>>('/dhikr');
      if (mounted)
        setState(() {
          groups = result.data!.cast<_Map>();
          failed = false;
        });
    } on DioException {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _open(String id) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => DhikrCircleScreen(id, quran: widget.quran)));
    if (mounted) await _list();
  }

  /// Counting alone: the count is kept on the phone at each bead, to resume later.
  Future<void> _alone(SoloBeads b) async {
    final keep = ref.read(soloBeadsProvider.notifier)..save(b);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _Beads(
          label: b.label,
          total: b.total,
          start: b.count,
          keep: (count) => keep.save(SoloBeads(b.label, b.total, count)),
        ),
      ),
    );
  }

  Future<void> _compose() async {
    final saved = await Navigator.of(context).push(MaterialPageRoute<_Map>(builder: (_) => const _Compose()));
    if (mounted && saved != null) await _open(saved['id'] as String);
  }

  /// Joins from a pasted invitation, or makes a group from its name alone (Quran).
  Future<void> _enter({required bool join}) async {
    final l = context.l10n;
    final typed = await _prompt(context, join ? l.dhikrJoinLink : l.dhikrNameAsk, limit: join ? 400 : 90);
    // The whole invitation can be pasted, link included.
    final value = join ? (_code.firstMatch(typed ?? '')?.group(0) ?? typed) : typed;
    if (!mounted || value == null || value.isEmpty) return;
    if (join && !_code.hasMatch(value)) {
      _notice(context, 'code');
      return;
    }
    setState(() => loading = true);
    try {
      final r = await _named(
        context,
        ref.read(dioProvider),
        join ? '/dhikr/$value' : '/dhikr',
        join ? <String, dynamic>{'action': 'join'} : <String, dynamic>{'name': value},
      );
      if (mounted && r != null) await _open(r['id'] as String);
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget _groupTile(_Map g) {
    final l = context.l10n;
    final mine = g['mine'] as int? ?? 0, counted = g['counted'] as int? ?? 0, left = mine - counted;
    final active = g['phase'] == 'active' && mine > 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: NafarColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(g['id'] as String),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: <Widget>[
                SizedBox.square(
                  dimension: 46,
                  child: Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      Positioned.fill(
                        child: CircularProgressIndicator(
                          value: active ? counted / mine : (g['phase'] == 'closed' ? 1 : 0),
                          strokeWidth: 4,
                          color: NafarBrand.gold,
                          backgroundColor: NafarBrand.sage,
                        ),
                      ),
                      Icon(
                        g['phase'] == 'closed' ? Icons.check : (active ? Icons.touch_app_outlined : Icons.group_outlined),
                        size: 21,
                        color: NafarBrand.emerald,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        g['name'] as String,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: NafarColors.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        active
                            ? (left > 0 ? l.dhikrMineLeft(_num(left)) : l.dhikrMineDone)
                            : l.dhikrMembers(_state(l, g['phase']), g['members'] as int? ?? 1),
                        style: TextStyle(
                          color: active && left > 0 ? NafarBrand.emerald : _muted,
                          fontWeight: active && left > 0 ? FontWeight.w700 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: _muted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Counting alone, over the picture of the beads.
  Widget _hero() {
    final l = context.l10n;
    const white = TextStyle(color: Colors.white);
    final gold = FilledButton.styleFrom(backgroundColor: NafarBrand.goldLight, foregroundColor: NafarBrand.emerald);
    return _Velvet(
      dim: .12,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 6, 20, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Navigator.of(context).canPop()
                    ? const BackButton(color: Colors.white)
                    : const SizedBox(height: 48),
              ),
              const SizedBox(height: 70),
              Semantics(
                header: true,
                child: Text(
                  l.dhikrTitle,
                  style: white.copyWith(
                    fontFamily: NafarTypography.displayFamily,
                    fontSize: 38,
                    height: 1.05,
                    fontWeight: FontWeight.w700,
                    shadows: const <Shadow>[Shadow(blurRadius: 12)],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(l.dhikrMyPace, style: white.copyWith(fontSize: 16)),
              const SizedBox(height: 20),
              if (ref.watch(soloBeadsProvider) case final SoloBeads b when b.count < b.total) ...<Widget>[
                FilledButton(
                  key: const Key('dhikr-resume'),
                  onPressed: () => _alone(b),
                  style: gold,
                  child: Text(l.dhikrResume(b.label, b.count, b.total), textAlign: TextAlign.center),
                ),
                const SizedBox(height: 10),
              ],
              FilledButton(
                onPressed: () async {
                  final f = await _pickAlone(context);
                  if (mounted && f != null) await _alone(SoloBeads(f.label, f.total, 0));
                },
                style: gold,
                child: Text(l.dhikrStartAlone),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: widget.quran ? AppBar(title: Text(l.dhikrQuranTitle)) : null,
      body: RefreshIndicator(
        onRefresh: _list,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 28),
          children: <Widget>[
            if (!widget.quran) _hero(),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      const SizedBox(height: 8),
                      _Heading(l.dhikrGroup, hint: widget.quran ? l.dhikrGroupQuranHint : l.dhikrGroupPitch),
                      FilledButton.icon(
                        key: const Key('dhikr-create'),
                        onPressed: loading ? null : () => widget.quran ? _enter(join: false) : _compose(),
                        icon: const Icon(Icons.group_add_outlined),
                        label: Text(l.dhikrCreate),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: loading ? null : () => _enter(join: true),
                        child: Text(l.dhikrJoinCode),
                      ),
                      const SizedBox(height: 18),
                      if (failed)
                        TextButton(
                          onPressed: _list,
                          child: Text(l.dhikrListError, textAlign: TextAlign.center),
                        ),
                      for (final g in groups) _groupTile(g),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A shared reading being prepared (Quran groups made here before they had their own page).
class _Plan {
  _Plan(this.label, this.total, this.ids, {required this.unit, required this.first});
  final String unit;
  final int first;
  final String label;
  final int total;
  final List<String> ids;
  _Map get json => <String, dynamic>{'label': label, 'total': total, 'people': ids, 'unit': unit, 'first': first};
  String preview(_Map people) {
    final base = total ~/ ids.length, extra = total % ids.length;
    return <String>[
      for (final (j, id) in ids.indexed)
        '${people[id]} · ${rangeText(unit, first + j * base + math.min(j, extra), base + (j < extra ? 1 : 0))}',
    ].join('   /   ');
  }
}

/// One group: invitations, shares, confirmations, then the closing words. Someone invited who has not
/// joined yet sees the door first.
class DhikrCircleScreen extends ConsumerStatefulWidget {
  const DhikrCircleScreen(this.id, {super.key, this.quran = false});
  final String id;

  /// Opened from "Coran en groupe": an empty group is there to share a reading.
  final bool quran;
  @override
  ConsumerState<DhikrCircleScreen> createState() => _DhikrCircleScreenState();
}

class _DhikrCircleScreenState extends ConsumerState<DhikrCircleScreen> {
  String get path => '/dhikr/${widget.id}';
  _Map? group, door;
  final plans = <_Plan>[];
  Timer? timer;
  bool pending = false, reading = false, failed = false;
  int revision = 0;
  AudioPlayer? player;
  int? confirmations;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    timer = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    timer?.cancel();
    unawaited(player?.dispose());
    super.dispose();
  }

  Future<void> _load() async {
    if (pending || reading || !mounted) return;
    reading = true;
    final stamp = revision;
    try {
      final result = await ref.read(dioProvider).get<_Map>(path);
      if (!mounted || revision != stamp) return;
      final data = result.data!;
      final done = (data['done'] as List<dynamic>).length;
      if (data['owner'] == data['me'] && confirmations != null && done > confirmations!) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.dhikrNewDone(done))));
      }
      confirmations = done;
      pendingInvitation = null; // shown: signing in need not bring back here
      setState(() {
        group = data;
        failed = false;
      });
    } on DioException catch (e) {
      if (mounted && group == null && e.response?.statusCode == 404) {
        await _knock();
        return;
      }
      if (mounted && revision == stamp) setState(() => failed = true);
    } finally {
      reading = false;
    }
  }

  /// Not a member yet: who invites, to what, and one button to join.
  Future<void> _knock() async {
    if (door != null) return;
    try {
      final r = await ref.read(dioProvider).get<_Map>('$path/door');
      if (!mounted) return;
      pendingInvitation = null;
      setState(() => door = r.data);
    } on DioException catch (e) {
      // A dead link must not keep taking the person back here instead of Home.
      if (const <int>{404, 422}.contains(e.response?.statusCode)) pendingInvitation = null;
      if (mounted) setState(() => failed = true);
    }
  }

  void _show(_Map saved) => setState(() {
    group = saved;
    failed = false;
  });

  Future<void> _retry() async {
    setState(() => failed = false);
    await _load();
  }

  Future<void> _invite(_Map invited) async {
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    final n = await showInvitePeopleSheet(
      context,
      hint: l.dhikrInviteHint,
      max: 50,
      already: <Person>[
        for (final e in invited.entries) Person(userId: e.key, displayName: e.value as String, region: ''),
      ],
      onInvite: (people) async {
        final r = await ref
            .read(dioProvider)
            .post<_Map>(
              path,
              data: <String, dynamic>{
                'action': 'invite',
                'ids': <String>[for (final p in people) p.userId],
              },
            );
        if (mounted) setState(() => group = r.data);
        return people.length;
      },
    );
    if (n != null && n > 0) messenger.showSnackBar(SnackBar(content: Text(l.inviteSent(n))));
  }

  Future<void> _edit(String action, [_Map? more]) async {
    if (pending) return;
    revision++;
    setState(() => pending = true);
    try {
      final result = await _named(context, ref.read(dioProvider), path, <String, dynamic>{'action': action, ...?more});
      if (mounted && result != null)
        setState(() {
          group = result;
          failed = false;
        });
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  /// Opens the beads, then the next dhikr of the share, until all is said or the person goes back.
  Future<void> _count(_Map task) async {
    final dio = ref.read(dioProvider), me = group!['me'] as String;
    int goal(_Map t) => (t['shares'] as _Map)[me] as int? ?? 0;
    int count(_Map t) => (t['counts'] as _Map)[me] as int? ?? 0;
    var left = <_Map>[
      task,
      for (final t in (group!['tasks'] as List<dynamic>).cast<_Map>())
        if (t['index'] != task['index'] && count(t) < goal(t)) t,
    ];
    while (left.isNotEmpty && mounted) {
      final t = left.first;
      left = left.sublist(1);
      final l = context.l10n;
      final on = await Navigator.of(context).push(
        MaterialPageRoute<bool>(
          builder: (_) => _Beads(
            label: t['label'] as String,
            total: goal(t),
            start: count(t),
            then: left.isEmpty ? l.dhikrDone : l.dhikrNext(left.first['label'] as String),
            save: (n) async {
              await dio.post<Object?>(path, data: <String, dynamic>{'action': 'count', 'index': t['index'], 'count': n});
            },
          ),
        ),
      );
      if (!mounted) return;
      if (on != true) break;
      if (left.isEmpty) {
        await _edit('done');
        return;
      }
    }
    if (mounted) await _load();
  }

  Future<void> _close({bool anyway = false}) async {
    final l = context.l10n;
    final msg = await _prompt(context, l.dhikrCloseAsk, initial: l.dhikrThanks, limit: 800);
    if (mounted && msg != null) await _edit('close', <String, dynamic>{'message': msg, 'anyway': anyway});
  }

  Future<void> _voice() async {
    final bytes = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _RecordNote(),
    );
    if (!mounted || bytes == null) return;
    setState(() => pending = true);
    try {
      await ref
          .read(dioProvider)
          .put<Object?>(
            '$path/voice',
            data: bytes,
            options: Options(contentType: 'application/octet-stream'),
          );
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) {
        setState(() => pending = false);
        await _load();
      }
    }
  }

  Future<void> _listen() async {
    try {
      final audio = player ??= AudioPlayer();
      if (audio.playing) {
        await audio.stop();
        return;
      }
      final response = await ref
          .read(dioProvider)
          .get<List<int>>('$path/voice', options: Options(responseType: ResponseType.bytes));
      if (!mounted) return;
      final source = Uri.dataFromBytes(response.data!, mimeType: 'audio/wav');
      await audio.setAudioSource(AudioSource.uri(source));
      if (mounted) {
        await audio.play();
        await audio.stop();
      }
    } on Object catch (e) {
      if (mounted) _notice(context, e);
    }
  }

  List<Widget> _invitations(_Map g) => <Widget>[
    FilledButton.icon(
      key: const Key('dhikr-invite'),
      icon: const Icon(Icons.person_add_alt),
      label: Text(context.l10n.dhikrInviteName),
      onPressed: pending ? null : () => _invite(g['invited'] as _Map? ?? const <String, dynamic>{}),
    ),
    const SizedBox(height: 8),
    OutlinedButton.icon(
      icon: const Icon(Icons.share_outlined),
      label: Text(context.l10n.dhikrInviteLink),
      onPressed: () => shareText(context, <String?>[
        "NAFAR · ${g['name']}",
        appLink(Routes.dhikrCircle(widget.id)),
        context.l10n.dhikrSharePath,
        widget.id,
      ]),
    ),
  ];

  List<Widget> _challenge(_Map g, bool mine) {
    final l = context.l10n, phase = g['phase'];
    return <Widget>[
              if (g['challenge'] != null && (phase == 'active' || phase == 'closed'))
                Card(
                  child: ExpansionTile(
                    title: Text(l.dhikrChallenge),
                    subtitle: Text(l.dhikrChallengeHint),
                    children: [
                      if (g['participating'] == true || (phase == 'active' && mine))
                        SwitchListTile(
                          title: Text(l.dhikrShareScore),
                          subtitle: Text(l.dhikrShareScoreHint),
                          value: g['participating'] == true,
                          onChanged: pending ? null : (v) => _edit(v ? 'rank_in' : 'rank_out'),
                        ),
                      if ((g['challenge'] as List<dynamic>).isEmpty)
                        ListTile(title: Text(l.dhikrNoChallenger)),
                      for (final row in (g['challenge'] as List<dynamic>).cast<_Map>())
                        ListTile(
                          leading: Text("#${row['place']}"),
                          title: Text(row['name'] as String),
                          subtitle: LinearProgressIndicator(value: (row['score'] as int) / 100),
                          trailing: Text("${row['score']} %"),
                        ),
                    ],
                  ),
                ),
    ];
  }

  List<Widget> _confirmMine(bool ready, bool sent) {
    final l = context.l10n;
    return <Widget>[
                FilledButton(
                  onPressed: !ready || sent || pending ? null : () => _edit('done'),
                  child: Text(sent ? l.dhikrDoneSent : l.dhikrDone),
                ),
              // Own beads, a printed Quran: no need to count again in the app.
              if (!ready && !sent)
                TextButton(
                  key: const Key('dhikr-elsewhere'),
                  onPressed: pending
                      ? null
                      : () async {
                          if (await _confirm(context, l.dhikrElsewhereAsk, l.dhikrDone) && mounted) {
                            await _edit('done', <String, dynamic>{'anyway': true});
                          }
                        },
                  child: Text(l.dhikrElsewhere),
                ),
    ];
  }

  List<Widget> _closing(_Map g, Set<String> assigned, List<String> done) {
    final l = context.l10n, people = g['members'] as _Map;
    return <Widget>[
                if (assigned.every(done.contains))
                  FilledButton(onPressed: pending ? null : _close, child: Text(l.dhikrClose))
                else
                  TextButton(
                    key: const Key('dhikr-close-anyway'),
                    onPressed: pending
                        ? null
                        : () async {
                            final missing = assigned.where((u) => !done.contains(u)).map((u) => people[u]).join(', ');
                            if (await _confirm(context, l.dhikrCloseAnywayAsk(missing), l.dhikrCloseAnyway) && mounted) {
                              await _close(anyway: true);
                            }
                          },
                    child: Text(l.dhikrCloseAnyway),
                  ),
    ];
  }

  List<Widget> _voiceButtons(_Map g) {
    final l = context.l10n, owner = g['owner'] == g['me'];
    return <Widget>[
                if (g['voice'] == true)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.volume_up),
                    onPressed: _listen,
                    label: Text(l.dhikrVoicePlay),
                  ),
                if (owner && g['voice'] != true)
                  FilledButton.icon(
                    icon: const Icon(Icons.mic_none),
                    label: Text(l.dhikrVoiceAdd),
                    onPressed: pending ? null : _voice,
                  ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final g = group;
    if (g == null)
      return Scaffold(
        appBar: door != null ? null : AppBar(),
        body: door != null
            ? _door(door!)
            : Center(
                child: failed
                    ? TextButton(onPressed: _retry, child: Text(context.l10n.retry))
                    : const CircularProgressIndicator(),
              ),
      );
    if (g['kind'] != 'quran' &&
        !(widget.quran && g['phase'] == 'waiting' && (g['plan'] as List<dynamic>? ?? const <dynamic>[]).isEmpty)) {
      return _board(g);
    }
    return _shared(g);
  }

  /// A shared reading of the Quran.
  Widget _shared(_Map g) {
    final l = context.l10n;
    final invited = g['invited'] as _Map? ?? const <String, dynamic>{};
    final me = g['me'] as String;
    final owner = g['owner'] == me;
    final people = g['members'] as _Map;
    final tasks = (g['tasks'] as List<dynamic>).cast<_Map>();
    final done = (g['done'] as List<dynamic>).cast<String>();
    final phase = g['phase'];
    final assigned = <String>{for (final t in tasks) ...(t['shares'] as _Map).keys};
    final mine = tasks.where((t) => (t['shares'] as _Map).containsKey(me)).toList();
    final ready = mine.isNotEmpty && mine.every((t) => (t['counts'] as _Map)[me] == (t['shares'] as _Map)[me]);
    return Scaffold(
      appBar: AppBar(
        title: Text(g['name'] as String),
        actions: <Widget>[IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: l.dhikrRefresh)],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: <Widget>[
              Text(l.dhikrMembers(_state(l, phase), people.length), style: Theme.of(context).textTheme.titleLarge),
              ..._challenge(g, mine.isNotEmpty),
              if (failed) Text(l.dhikrStale),
              if (pending) const LinearProgressIndicator(),
              if (phase == 'waiting') ...<Widget>[
                const SizedBox(height: 8),
                Text(people.values.join(' · ')),
                if (owner) ...<Widget>[
                  const SizedBox(height: 16),
                  if (invited.isNotEmpty) ...<Widget>[
                    Text(l.dhikrInvitedList(invited.values.join(' · '))),
                    const SizedBox(height: 8),
                  ],
                  ..._invitations(g),
                  const SizedBox(height: 8),
                  Text(l.dhikrPrivate),
                  SelectableText(widget.id),
                  const SizedBox(height: 12),
                  for (var i = 0; i < plans.length; i++)
                    Card(
                      child: ListTile(
                        title: Text('${plans[i].label} · ${plans[i].total}'),
                        subtitle: Text(plans[i].preview(people)),
                        trailing: IconButton(
                          tooltip: l.dhikrRemove,
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: pending ? null : () => setState(() => plans.removeAt(i)),
                        ),
                      ),
                    ),
                  if (plans.isEmpty)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.menu_book),
                      label: Text(l.dhikrShareQuran),
                      onPressed: pending
                          ? null
                          : () async {
                              final f = await _reading(context, people);
                              if (mounted && f != null) setState(() => plans.add(f));
                            },
                    ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: pending || plans.isEmpty
                        ? null
                        : () => _edit('launch', <String, dynamic>{
                            'formulas': plans.map((p) => p.json).toList(),
                            'roster': people.keys.toList(),
                          }),
                    child: Text(l.dhikrLaunch),
                  ),
                ] else
                  Text(l.dhikrPreparing),
              ],
              for (final t in tasks) _readingCard(t, owner, people, me, phase == 'active'),
              if (phase == 'active' && mine.isNotEmpty) ..._confirmMine(ready, done.contains(me)),
              if (phase == 'active' && !owner && mine.isEmpty) Text(l.dhikrNoShare),
              if (owner && phase == 'active') ...<Widget>[
                Text(l.dhikrConfirmations(done.length, assigned.length)),
                for (final uid in assigned)
                  ListTile(
                    title: Text(people[uid] as String),
                    leading: Icon(done.contains(uid) ? Icons.check_circle : Icons.hourglass_empty),
                  ),
                ..._closing(g, assigned, done),
              ],
              if (phase == 'closed') ...<Widget>[
                const SizedBox(height: 18),
                Text(g['message'] as String, style: Theme.of(context).textTheme.titleLarge),
                ..._voiceButtons(g),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _readingCard(_Map t, bool owner, _Map people, String me, bool active) {
    final starts = t['starts'] as _Map, shares = t['shares'] as _Map, counts = t['counts'] as _Map;
    final unit = t['unit'] as String;
    final amount = shares[me] as int? ?? 0, done = counts[me] as int? ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (owner)
              for (final uid in starts.keys)
                Text(
                  '${people[uid]} · ${rangeText(unit, starts[uid] as int, shares[uid] as int)} · ${counts[uid] ?? 0}/${shares[uid]}',
                ),
            if (amount > 0) ...<Widget>[
              Text(context.l10n.dhikrMyReading(rangeText(unit, starts[me] as int, amount))),
              LinearProgressIndicator(value: done / amount),
              if (active && done < amount)
                FilledButton(
                  onPressed: pending
                      ? null
                      : () async {
                          final start = (starts[me] as int) + done;
                          final n = unit == 'verse' ? math.min(10, amount - done) : 1;
                          final ok = await Navigator.of(context)
                              .push(MaterialPageRoute<bool>(builder: (_) => _Reader(unit, start, n)));
                          if (ok == true && mounted)
                            await _edit('count', <String, dynamic>{'index': t['index'], 'count': done + n});
                        },
                  child: Text(context.l10n.dhikrRead(done, amount)),
                ),
            ],
          ],
        ),
      ),
    );
  }

}

class _RecordNote extends StatefulWidget {
  const _RecordNote();
  @override
  State<_RecordNote> createState() => _RecordNoteState();
}

class _RecordNoteState extends State<_RecordNote> {
  final mic = AudioRecorder();
  final bytes = BytesBuilder();
  StreamSubscription<Uint8List>? sub;
  Timer? timer;
  bool active = false, busy = false;
  String Function(AppLocalizations)? issue;
  int seconds = 0;

  Future<void> start() async {
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      if (!await mic.hasPermission()) throw StateError('permission');
      if (!mounted) return;
      final stream = await mic.startStream(
        const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1),
      );
      if (!mounted) {
        await mic.stop();
        return;
      }
      bytes.clear();
      active = true;
      seconds = 0;
      sub = stream.listen(
        (b) {
          final left = 960000 - bytes.length;
          if (left > 0) bytes.add(b.length > left ? b.sublist(0, left) : b);
        },
        onError: (Object _) {
          unawaited(stop());
        },
      );
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => seconds++);
        if (seconds >= 30) unawaited(stop());
      });
    } on Object {
      issue = (l) => l.dhikrMicOff;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> stop() async {
    if (!active || busy) return;
    timer?.cancel();
    busy = true;
    try {
      await mic.stop();
      await sub?.cancel();
      if (bytes.length < 3200) issue = (l) => l.dhikrVoiceShort;
    } on Object {
      issue = (l) => l.dhikrVoiceCut;
    } finally {
      if (mounted)
        setState(() {
          active = false;
          busy = false;
        });
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    unawaited(sub?.cancel());
    unawaited(mic.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.dhikrVoiceTitle),
    content: Text(issue?.call(context.l10n) ?? context.l10n.dhikrVoiceHint(seconds)),
    actions: <Widget>[
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
      TextButton(
        onPressed: busy
            ? null
            : active
            ? stop
            : start,
        child: Text(active ? context.l10n.dhikrStop : context.l10n.dhikrRecord),
      ),
      if (!active && !busy && issue == null && bytes.length >= 3200)
        FilledButton(onPressed: () => Navigator.pop(context, bytes.takeBytes()), child: Text(context.l10n.dhikrSend)),
    ],
  );
}

class _Beads extends StatefulWidget {
  const _Beads({required this.label, required this.total, required this.start, this.save, this.keep, this.then});
  final String label;
  final int total, start;
  final Future<void> Function(int)? save;

  /// What comes once the goal is reached; pops with true.
  final String? then;

  /// Told at each bead when counting alone.
  final void Function(int)? keep;
  @override
  State<_Beads> createState() => _BeadsState();
}

class _BeadsState extends State<_Beads> {
  late int count = widget.start;
  late int confirmed = widget.start;
  Timer? timer;
  bool syncing = false, failed = false, exiting = false;
  late int beads = widget.total >= 100 ? 100 : 33;
  double yaw = 0;
  bool vibration = true, zoom = false;
  Offset delta = Offset.zero;
  Offset origin = Offset.zero;
  double peak = 0;
  bool rejected = false;
  double pull = 0;

  Widget macro(double position) {
    const side = 72.0;
    final offset = (position - position.floor()) * side;
    return ClipRRect(
      borderRadius: BorderRadius.circular(56),
      child: ColoredBox(
        color: const Color(0xffecdfc9),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(width: 4, color: const Color(0xff5d3720)),
            for (int i = -4; i < 4; i++)
              Transform.translate(
                offset: Offset(0, side * i + offset),
                child: Container(
                  width: 69,
                  height: 69,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Color(0x650e0500), offset: Offset(4, 7), blurRadius: 6)],
                    image: DecorationImage(image: AssetImage('assets/nafar/kok.webp'), fit: BoxFit.cover),
                  ),
                ),
              ),
            const Align(
              alignment: Alignment.centerLeft,
              child: Icon(Icons.arrow_right, color: _green, size: 30),
            ),
            const Align(
              alignment: Alignment.centerRight,
              child: Icon(Icons.arrow_left, color: _green, size: 30),
            ),
          ],
        ),
      ),
    );
  }

  void tick() {
    if (count >= widget.total || exiting) return;
    setState(() => count++);
    widget.keep?.call(count);
    if (vibration) {
      if (!webBuzz()) unawaited(HapticFeedback.mediumImpact());
    }
    if (widget.save == null) return;
    if (count == widget.total) {
      timer?.cancel();
      unawaited(sync());
    } else if (timer?.isActive != true) {
      timer = Timer(const Duration(milliseconds: 900), () => unawaited(sync()));
    }
  }

  Future<void> sync() async {
    if (widget.save == null || syncing || count == confirmed) return;
    syncing = true;
    try {
      while (mounted && confirmed < count) {
        final n = count;
        await widget.save!(n);
        confirmed = n;
        failed = false;
      }
    } on Object {
      failed = true;
    } finally {
      syncing = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> leave({bool on = false}) async {
    if (exiting || syncing) return;
    exiting = true;
    await sync();
    if (!mounted) return;
    if (failed) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(context.l10n.dhikrPendingTitle),
          content: Text(context.l10n.dhikrPendingAsk(confirmed)),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.l10n.dhikrStay)),
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(context.l10n.dhikrLeave)),
          ],
        ),
      );
      if (!mounted || discard != true) {
        exiting = false;
        return;
      }
    }
    if (mounted) Navigator.of(context).pop(on);
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  /// How the beads look and feel; none of it changes the count.
  Future<void> _settings() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(
      builder: (c, redraw) {
        final l = c.l10n;
        void set(VoidCallback change) {
          setState(change);
          redraw(() {});
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(l.dhikrSettings, style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final n in const <int>[33, 99, 100])
                    _Choice(text: l.dhikrBeads(n), selected: beads == n, onSelected: (_) => set(() => beads = n)),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.dhikrVibrate),
                value: vibration,
                onChanged: (v) => set(() => vibration = v),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.dhikrCenter),
                subtitle: Text(l.dhikrTurn),
                trailing: const Icon(Icons.center_focus_strong_outlined),
                onTap: () => set(() => yaw = 0),
              ),
            ],
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final done = count == widget.total;
    final arabic = _usual[widget.label];
    final reduced = MediaQuery.disableAnimationsOf(context);
    return PopScope<Object?>(
      canPop: widget.save == null || count == confirmed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(leave());
      },
      child: Scaffold(
        backgroundColor: const Color(0xfffaf6eb),
        bottomNavigationBar: _Footer(
          children: <Widget>[
            if (done && widget.then != null)
              FilledButton(
                key: const Key('dhikr-then'),
                onPressed: syncing ? null : () => leave(on: true),
                child: Text(widget.then!),
              )
            else
              FilledButton(onPressed: leave, child: Text(done ? l.dhikrFinish : l.dhikrBack)),
          ],
        ),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: Text(l.dhikrMine),
          actions: <Widget>[
            IconButton(tooltip: l.dhikrSettings, onPressed: _settings, icon: const Icon(Icons.tune)),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      widget.label,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 24, color: _green),
                    ),
                  ),
                  if (arabic != null)
                    Text(
                      arabic,
                      textDirection: TextDirection.rtl,
                      style: const TextStyle(fontFamily: 'Amiri Quran', fontSize: 28, height: 1.9, color: _green),
                    ),
                  const SizedBox(height: 26),
                  Semantics(
                    label: l.dhikrBeadsLabel,
                    value: '$count / ${widget.total}',
                    child: GestureDetector(
                      key: const Key('dhikr-beads'),
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onHorizontalDragUpdate: zoom
                          ? null
                          : (e) => setState(() => yaw = (yaw + e.delta.dx * .017) % (2 * math.pi)),
                      onVerticalDragStart: (e) {
                        origin = e.globalPosition;
                        delta = Offset.zero;
                        peak = 0;
                        rejected = false;
                      },
                      onVerticalDragUpdate: (e) {
                        if (done) return;
                        delta = e.globalPosition - origin;
                        peak = math.max(peak, delta.dy);
                        if (peak - delta.dy > 9 || delta.dx.abs() > 22) rejected = true;
                        setState(
                          () => pull = rejected || reduced ? 0 : (delta.dy / 44).clamp(0.0, 1.0).toDouble(),
                        );
                      },
                      onVerticalDragCancel: () => setState(() => pull = 0),
                      onVerticalDragEnd: (_) {
                        final ok = !rejected && delta.dy >= 44;
                        setState(() => pull = 0);
                        if (ok) tick();
                      },
                      child: SizedBox.square(
                        dimension: math.min(MediaQuery.sizeOf(context).width - 32, 340.0),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(begin: widget.start.toDouble(), end: count + pull),
                          duration: reduced ? Duration.zero : Duration(milliseconds: pull > 0 ? 36 : 165),
                          curve: Curves.easeOut,
                          builder: (_, v, child) => zoom
                              ? Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                  children: [
                                    SizedBox(width: 105, child: macro(v)),
                                    if (child != null) Flexible(child: child),
                                  ],
                                )
                              : CustomPaint(painter: _Rosary(v, yaw, beads), child: child),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xeefaf6eb),
                                borderRadius: BorderRadius.circular(28),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '$count',
                                    style: const TextStyle(
                                      fontSize: 34,
                                      fontWeight: FontWeight.bold,
                                      color: _green,
                                    ),
                                  ),
                                  Text('/ ${widget.total}', style: const TextStyle(color: _green)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(done ? Icons.check_circle : Icons.swipe_down_outlined, color: _green, size: 22),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          done ? l.dhikrReached : l.dhikrPull,
                          style: const TextStyle(color: _green, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() => zoom = !zoom),
                    icon: Icon(zoom ? Icons.zoom_out : Icons.zoom_in),
                    label: Text(zoom ? l.dhikrZoomOut : l.dhikrZoomIn),
                  ),
                  if (failed) TextButton(onPressed: sync, child: Text(l.dhikrOffline)),
                  if (widget.save != null && !failed)
                    Text(l.dhikrSaved(confirmed), style: const TextStyle(color: _muted, fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Rosary extends CustomPainter {
  const _Rosary(this.position, this.yaw, this.n);
  final double position, yaw;
  final int n;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final center = Offset(w * .50, w * .43);
    final wood = Paint()..color = const Color(0xff61351d);
    final cord = Paint()
      ..color = const Color(0xff4c2c19)
      ..strokeWidth = 1.9
      ..style = PaintingStyle.stroke;
    // Perspective projection around the vertical axis. A shallow bend keeps the thread visible edge-on.
    ({Offset p, double z, double s}) point(double angle) {
      final a = angle * math.pi * 2;
      final x = -.384 * math.sin(a), y = .365 * math.cos(a), z = .044 * math.sin(2 * a) + .04 * math.cos(a);
      final depth = x * math.sin(yaw) + z * math.cos(yaw);
      final scale = 1 / (1 - depth * .61);
      return (p: center + Offset(x * math.cos(yaw) - z * math.sin(yaw), y) * w * scale, z: depth, s: scale);
    }

    final loop = Path();
    for (int i = 0; i <= 160; i++) {
      final p = point(i / 160).p;
      if (i == 0) {
        loop.moveTo(p.dx, p.dy);
      } else {
        loop.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(loop, cord);
    final nodes = List.generate(n, (i) {
      final a = (i + .5 + position) / n;
      return (id: i, node: point(a));
    })..sort((a, b) => a.node.z.compareTo(b.node.z));
    final end = point(position / n).p;
    canvas.save();
    canvas.translate(end.dx, end.dy);
    final angle = math.atan2(center.dx - end.dx, end.dy - center.dy);
    canvas.rotate(angle);
    canvas.scale(w / 340);
    canvas.drawLine(Offset.zero, const Offset(0, 49), cord);
    final handle = Path()
      ..moveTo(-5, 3)
      ..quadraticBezierTo(-10, 9, -4, 15)
      ..quadraticBezierTo(-2, 24, -4, 31)
      ..quadraticBezierTo(0, 39, 4, 31)
      ..quadraticBezierTo(2, 24, 4, 15)
      ..quadraticBezierTo(10, 9, 5, 3)
      ..close();
    canvas.drawPath(
      handle,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xff371707), Color(0xffbf8455), Color(0xff59270e), Color(0xff291405)],
        ).createShader(const Rect.fromLTWH(-7, 0, 14, 35)),
    );
    for (final side in [-1.0, 1.0]) {
      final tip = Offset(side * 7, 51);
      canvas.drawLine(const Offset(0, 39), tip, cord);
      canvas.drawCircle(tip, 3, wood);
    }
    canvas.restore();
    for (final b in nodes) {
      final p = b.node.p;
      final r = w * 1.14 / n * b.node.s;
      canvas.drawCircle(
        p + Offset(.14 * r, .31 * r),
        r * 1.06,
        Paint()
          ..color = const Color(0x39251306)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * .24),
      );
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.scale(r);
      canvas.drawCircle(
        Offset.zero,
        1,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-.47, -.56),
            radius: .85,
            colors: [
              const Color(0xfff4d2aa),
              Color.lerp(const Color(0xffa96d42), const Color(0xff764226), (b.id % 7) / 7)!,
              const Color(0xff542610),
              const Color(0xff251208),
            ],
            stops: const [0, .19, .68, 1],
          ).createShader(const Rect.fromLTWH(-1, -1, 2, 2)),
      );
      canvas.drawOval(const Rect.fromLTWH(-.46, -.65, .41, .21), Paint()..color = const Color(0x8dfff8ea));
      canvas.rotate(b.id * .59 + yaw);
      canvas.clipPath(Path()..addOval(const Rect.fromLTWH(-1, -1, 2, 2)));
      for (int j = 0; j < 4; j++) {
        final y = -.5 + .28 * j;
        canvas.drawPath(
          Path()
            ..moveTo(-1, y)
            ..quadraticBezierTo(.3, y + .34, 1, y - .2),
          Paint()
            ..color = const Color(0x352e1000)
            ..style = PaintingStyle.stroke
            ..strokeWidth = .055,
        );
      }
      canvas.restore();
    }
    for (final i in n == 100 ? [25, 50, 75] : [n ~/ 3, 2 * n ~/ 3]) {
      final a = (position + i) / n;
      final p = point(a).p, t = point(a + .001).p - p;
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(t.direction);
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: w * .46 / n, height: w * 2.1 / n), wood);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Rosary old) => position != old.position || yaw != old.yaw || n != old.n;
}
