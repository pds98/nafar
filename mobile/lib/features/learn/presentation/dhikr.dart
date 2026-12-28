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
import '../../../core/models/watch.dart' show Person;
import '../../../core/router/routes.dart';
import '../../mushaf/data/mushaf_repository.dart';
import '../../watch/presentation/quick_profile.dart';
import '../../watch/presentation/share_invite.dart';
import '../application/solo_beads.dart';
import '../data/learn_models.dart' as learn show Formula;

import 'buzz_stub.dart' if (dart.library.js_interop) 'buzz_web.dart';

part 'reading.dart';

typedef _Map = Map<String, dynamic>;
const _green = Color(0xff094934);
const _gold = Color(0xffe6be72);

String _state(AppLocalizations l, Object? phase) => switch (phase) {
  'waiting' => l.dhikrWaiting,
  'active' => l.dhikrActive,
  _ => l.dhikrClosed,
};

/// The Arabic of the usual invocations (dhikr, not Quranic text: the basmala is left as typed).
const _arabic = <String, String>{
  'Astaghfirullah': learn.Formula.istighfar,
  'Subhanallah': learn.Formula.subhanallah,
  'Alhamdulillah': learn.Formula.alhamdulillah,
  'Allahu akbar': learn.Formula.takbir,
};

bool _needsProfile(Object e) =>
    e is DioException && const {'connect_profile_required', 'rules_outdated'}.contains(ApiException.from(e).code);

void _notice(BuildContext context, Object e) {
  final message = e is DioException && e.response != null ? ApiException.from(e) : null;
  final l = context.l10n;
  // The server explains a refused step in French only.
  final french = Localizations.localeOf(context).languageCode == 'fr';
  final text = switch (message?.code) {
    'connect_profile_required' => l.dhikrErrProfile,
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
  bool noProfile = false, failed = false;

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
          noProfile = failed = false;
        });
    } on DioException catch (e) {
      if (mounted)
        setState(() {
          noProfile = _needsProfile(e);
          failed = !noProfile;
        });
    }
  }

  Future<void> _open(String id) async {
    await openDhikrCircle(context, id);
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

  Future<void> _create(bool join) async {
    if (noProfile) {
      // Asked once: the name the others see, and the 18+ declaration.
      if (!await showQuickProfile(context) || !mounted) return;
      await _list();
      if (!mounted) return;
    }
    final l = context.l10n;
    final typed = await _prompt(context, join ? l.dhikrCodeAsk : l.dhikrNameAsk);
    // The whole invitation can be pasted, link included.
    final value = join ? (_code.firstMatch(typed ?? '')?.group(0) ?? typed) : typed;
    if (!mounted || value == null || value.isEmpty) return;
    if (join && !_code.hasMatch(value)) {
      _notice(context, 'code');
      return;
    }
    setState(() => loading = true);
    try {
      final r = await ref
          .read(dioProvider)
          .post<_Map>(
            join ? '/dhikr/$value' : '/dhikr',
            data: join ? <String, dynamic>{'action': 'join'} : <String, dynamic>{'name': value},
          );
      if (mounted) await _open(r.data!['id'] as String);
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.quran ? context.l10n.dhikrQuranTitle : context.l10n.dhikrTitle)),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: RefreshIndicator(
          onRefresh: _list,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            children: <Widget>[
              if (!widget.quran)
                Card(
                  color: _green,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.asset(
                            'assets/nafar/misbaha.webp',
                            height: 174,
                            fit: BoxFit.contain,
                            colorBlendMode: BlendMode.srcOver,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          context.l10n.dhikrMyPace,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 18),
                        if (ref.watch(soloBeadsProvider) case final SoloBeads b when b.count < b.total) ...<Widget>[
                          FilledButton(
                            key: const Key('dhikr-resume'),
                            onPressed: () => _alone(b),
                            style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _green),
                            child: Text(
                              context.l10n.dhikrResume(b.label, b.count, b.total),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        FilledButton(
                          onPressed: () async {
                            final f = await _formula(context, const <String, dynamic>{'me': ''}, solo: true);
                            if (!context.mounted || f == null) return;
                            await _alone(SoloBeads(f.label, f.total, 0));
                          },
                          style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _green),
                          child: Text(context.l10n.dhikrStartAlone),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              Text(context.l10n.dhikrGroup, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(
                widget.quran
                    ? context.l10n.dhikrGroupQuranHint
                    : context.l10n.dhikrGroupHint,
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: loading ? null : () => _create(false),
                icon: const Icon(Icons.group_add_outlined),
                label: Text(context.l10n.dhikrCreate),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: loading ? null : () => _create(true),
                child: Text(context.l10n.dhikrJoinCode),
              ),
              if (noProfile)
                TextButton(
                  onPressed: () async {
                    if (await showQuickProfile(context) && mounted) await _list();
                  },
                  child: Text(context.l10n.dhikrListProfile, textAlign: TextAlign.center),
                ),
              if (failed)
                TextButton(
                  onPressed: _list,
                  child: Text(context.l10n.dhikrListError, textAlign: TextAlign.center),
                ),
              for (final g in groups)
                ListTile(
                  title: Text(g['name'] as String),
                  subtitle: Text(_state(context.l10n, g['phase'])),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(g['id'] as String),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Map<String, int> dhikrShares(int total, Iterable<String> selected, int row) {
  final ids = selected.toSet().toList();
  if (ids.isEmpty || total < ids.length || total > 1000000) return <String, int>{};
  final base = total ~/ ids.length, extra = total % ids.length;
  return <String, int>{
    for (var i = 0; i < ids.length; i++) ids[i]: base + ((i - row) % ids.length < extra ? 1 : 0),
  };
}

String _division(AppLocalizations l, int total, int n) {
  if (n == 0) return l.dhikrPickPeople;
  if (total < n || total > 1000000)
    return l.dhikrTooFew;
  final base = total ~/ n, extra = total % n;
  return extra == 0
      ? l.dhikrEven(total, n, base)
      : '$total ÷ $n · $extra × ${base + 1} + ${n - extra} × $base';
}

class _Plan {
  _Plan(this.label, this.total, this.ids, {this.unit = 'dhikr', this.first = 1, this.everyone = false});
  final bool everyone;
  final String unit;
  final int first;
  final String label;
  final int total;
  final List<String> ids;
  _Map get json => <String, dynamic>{'label': label, 'total': total, 'people': ids, 'unit': unit, 'first': first};
  _Plan resolve(_Map people) => everyone ? _Plan(label, total, people.keys.toList(), everyone: true) : this;
  String preview(AppLocalizations l, _Map people, int row) {
    if (unit == 'dhikr') {
      final parts = dhikrShares(total, ids, row);
      return <String>[
        _division(l, total, ids.length),
        for (final e in parts.entries) '${people[e.key]} · ${l.dhikrTimes(e.value)}',
      ].join('\n');
    }
    return List<String>.generate(ids.length, (j) {
      final n = total ~/ ids.length + ((j - row) % ids.length < total % ids.length ? 1 : 0);
      final a = (first + j * (total ~/ ids.length) + math.min(j, total % ids.length)).toInt();
      return '${people[ids[j]]} · ${rangeText(unit, a, n)}';
    }).join('   /   ');
  }
}

Future<_Plan?> _formula(BuildContext context, _Map people, {bool solo = false, int row = 0, _Plan? initial}) {
  final l = context.l10n;
  const other = '…';
  final chosen = initial?.ids.toSet() ?? people.keys.toSet();
  var label = initial?.label ?? 'Astaghfirullah';
  var total = initial?.total ?? 100;
  const suggestions = <String>[
    'Astaghfirullah',
    'Bismillahir Rahmanir Rahim',
    'La ilaha illallah',
    'Subhanallah',
    'Alhamdulillah',
    'Allahu akbar',
  ];
  final preset = suggestions.contains(label) ? label : other;
  var custom = preset == other;
  return showDialog<_Plan>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, redraw) {
        final parts = dhikrShares(total, people.keys.where(chosen.contains), row);
        return AlertDialog(
          title: Text(solo ? l.dhikrMine : l.dhikrNewFormula),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              DropdownButtonFormField<String>(
                initialValue: preset,
                isExpanded: true,
                items: <DropdownMenuItem<String>>[
                  for (final s in [...suggestions, other])
                    DropdownMenuItem(
                      value: s,
                      child: Text(s == other ? l.dhikrOther : s, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => redraw(() {
                  custom = v == other;
                  label = custom ? '' : v!;
                }),
              ),
              if (custom)
                TextFormField(
                  key: const ValueKey<String>('custom'),
                  initialValue: label,
                  maxLength: 140,
                  decoration: InputDecoration(labelText: l.dhikrInvocation),
                  onChanged: (v) => redraw(() => label = v.trim()),
                ),
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey<String>('total'),
                initialValue: total.toString(),
                keyboardType: TextInputType.number,
                inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: l.dhikrTotal),
                onChanged: (v) => redraw(() => total = int.tryParse(v) ?? 0),
              ),
              if (!solo) ...<Widget>[
                const SizedBox(height: 12),
                Text(l.dhikrHowMany),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    IconButton.filledTonal(
                      key: const Key('dhikr-fewer'),
                      onPressed: chosen.length < 2 ? null : () => redraw(() => chosen.remove(people.keys.lastWhere(chosen.contains))),
                      icon: const Icon(Icons.remove),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        '${chosen.length}',
                        key: const Key('dhikr-people'),
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton.filledTonal(
                      key: const Key('dhikr-more'),
                      onPressed: chosen.length == people.length
                          ? null
                          : () => redraw(() => chosen.add(people.keys.firstWhere((k) => !chosen.contains(k)))),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                Text(l.dhikrPeopleOf(chosen.length, people.length)),
                Text(_division(l, total, chosen.length), style: const TextStyle(fontWeight: FontWeight.bold)),
                if (chosen.length == people.length)
                  Text(l.dhikrEveryoneHint),
                TextButton(
                  onPressed: () => redraw(() {
                    if (chosen.isEmpty) {
                      chosen.addAll(people.keys);
                    } else {
                      chosen.clear();
                    }
                  }),
                  child: Text(chosen.isEmpty ? l.dhikrAll : l.dhikrNone),
                ),
                for (final m in people.entries)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(m.value as String),
                    subtitle: parts.containsKey(m.key) ? Text(l.dhikrTimes(parts[m.key]!)) : null,
                    value: chosen.contains(m.key),
                    onChanged: (v) => redraw(() {
                      if (v == true) {
                        chosen.add(m.key);
                      } else {
                        chosen.remove(m.key);
                      }
                    }),
                  ),
              ],
              if (solo && (total < chosen.length || total > 1000000))
                Text(l.dhikrLimit),
            ],
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(c), child: Text(context.l10n.cancel)),
            FilledButton(
              onPressed: label.isEmpty || chosen.isEmpty || total < chosen.length || total > 1000000
                  ? null
                  : () => Navigator.pop(
                      c,
                      _Plan(
                        label,
                        total,
                        people.keys.where(chosen.contains).toList(),
                        everyone: !solo && chosen.length == people.length,
                      ),
                    ),
              child: Text(solo ? l.dhikrStart : l.dhikrSplit),
            ),
          ],
        );
      },
    ),
  );
}

/// One group: invitations, shares, confirmations, then the closing words. Someone invited who has not
/// joined yet sees the door first.
class DhikrCircleScreen extends ConsumerStatefulWidget {
  const DhikrCircleScreen(this.id, {super.key});
  final String id;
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
      setState(() {
        group = data;
        failed = false;
      });
    } on DioException catch (e) {
      if (mounted && group == null && (_needsProfile(e) || e.response?.statusCode == 404)) {
        await _knock(_needsProfile(e));
        return;
      }
      if (mounted && revision == stamp) setState(() => failed = true);
    } finally {
      reading = false;
    }
  }

  bool asked = false;

  /// Not a member yet: who invites, to what, and one button to join.
  Future<void> _knock(bool profile) async {
    if (door != null) return;
    if (profile) {
      if (asked) return;
      asked = true;
      if (!await showQuickProfile(context) || !mounted) {
        if (mounted) setState(() => failed = true);
        return;
      }
    }
    try {
      final r = await ref.read(dioProvider).get<_Map>('$path/door');
      if (mounted) setState(() => door = r.data);
    } on DioException {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _retry() async {
    asked = false;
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

  Widget _door(_Map d) {
    final l = context.l10n;
    final open = d['phase'] == 'waiting';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Image.asset('assets/nafar/misbaha.webp', height: 170, fit: BoxFit.contain),
              const SizedBox(height: 20),
              Text(
                d['name'] as String,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(l.dhikrDoor(d['host'] as String), textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(open ? l.dhikrDoorHint : l.dhikrDoorShut, textAlign: TextAlign.center),
              const SizedBox(height: 24),
              if (open)
                FilledButton(
                  key: const Key('dhikr-join'),
                  onPressed: pending ? null : () => _edit('join'),
                  child: Text(l.dhikrJoin),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _edit(String action, [_Map? more]) async {
    if (pending) return;
    revision++;
    setState(() => pending = true);
    try {
      final result = await ref
          .read(dioProvider)
          .post<_Map>(path, data: <String, dynamic>{'action': action, ...?more});
      if (mounted)
        setState(() {
          group = result.data;
          failed = false;
        });
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> _count(_Map task, int start, int total) async {
    final dio = ref.read(dioProvider);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _Beads(
          label: task['label'] as String,
          total: total,
          start: start,
          save: (count) async {
            await dio.post<Object?>(
              path,
              data: <String, dynamic>{'action': 'count', 'index': task['index'], 'count': count},
            );
          },
        ),
      ),
    );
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

  @override
  Widget build(BuildContext context) {
    final g = group;
    if (g == null)
      return Scaffold(
        appBar: AppBar(),
        body: door != null
            ? _door(door!)
            : Center(
                child: failed
                    ? TextButton(onPressed: _retry, child: Text(context.l10n.retry))
                    : const CircularProgressIndicator(),
              ),
      );
    final l = context.l10n;
    final invited = g['invited'] as _Map? ?? const <String, dynamic>{};
    final me = g['me'] as String;
    final owner = g['owner'] == me;
    final people = g['members'] as _Map;
    final resolved = plans.map((p) => p.resolve(people)).toList();
    final invalid = resolved.any((p) => p.ids.length > p.total);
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
              if (g['challenge'] != null && (phase == 'active' || phase == 'closed'))
                Card(
                  child: ExpansionTile(
                    title: Text(l.dhikrChallenge),
                    subtitle: Text(l.dhikrChallengeHint),
                    children: [
                      if (g['participating'] == true || (phase == 'active' && mine.isNotEmpty))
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
                  FilledButton.icon(
                    key: const Key('dhikr-invite'),
                    icon: const Icon(Icons.person_add_alt),
                    label: Text(l.dhikrInviteName),
                    onPressed: pending ? null : () => _invite(invited),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.share_outlined),
                    label: Text(l.dhikrInviteLink),
                    onPressed: () => shareText(context, <String?>[
                      "NAFAR · ${g['name']}",
                      appLink(Routes.dhikrCircle(widget.id)),
                      l.dhikrSharePath,
                      widget.id,
                    ]),
                  ),
                  const SizedBox(height: 8),
                  Text(l.dhikrPrivate),
                  SelectableText(widget.id),
                  const SizedBox(height: 12),
                  for (var i = 0; i < plans.length; i++)
                    Card(
                      child: ListTile(
                        title: Text('${resolved[i].label} · ${resolved[i].total}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(resolved[i].preview(l, people, i)),
                            if (resolved[i].unit == 'dhikr')
                              TextButton.icon(
                                icon: const Icon(Icons.edit_outlined),
                                label: Text(l.dhikrEdit),
                                onPressed: pending
                                    ? null
                                    : () async {
                                        final f = await _formula(context, people, row: i, initial: resolved[i]);
                                        if (mounted && f != null) setState(() => plans[i] = f);
                                      },
                              ),
                          ],
                        ),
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
                  if (plans.isEmpty || plans.first.unit == 'dhikr')
                    OutlinedButton(
                      onPressed: pending
                          ? null
                          : () async {
                              final f = await _formula(context, people, row: plans.length);
                              if (f != null && mounted) setState(() => plans.add(f));
                            },
                      child: Text(l.dhikrAddFormula),
                    ),
                  if (resolved.any((p) => p.everyone))
                    Text(l.dhikrEveryoneNote),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: pending || invalid || plans.isEmpty
                        ? null
                        : () => _edit('launch', <String, dynamic>{
                            'formulas': resolved.map((p) => p.json).toList(),
                            'roster': people.keys.toList(),
                          }),
                    child: Text(l.dhikrLaunch),
                  ),
                ] else
                  Text(l.dhikrPreparing),
              ],
              for (final t in tasks) _task(t, owner, people, me, phase == 'active'),
              if (phase == 'active' && mine.isNotEmpty)
                FilledButton(
                  onPressed: !ready || done.contains(me) || pending ? null : () => _edit('done'),
                  child: Text(done.contains(me) ? l.dhikrDoneSent : l.dhikrDone),
                ),
              // Own beads, a printed Quran: no need to count again in the app.
              if (phase == 'active' && mine.isNotEmpty && !ready && !done.contains(me))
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
              if (phase == 'active' && !owner && mine.isEmpty) Text(l.dhikrNoShare),
              if (owner && phase == 'active') ...<Widget>[
                Text(l.dhikrConfirmations(done.length, assigned.length)),
                for (final uid in assigned)
                  ListTile(
                    title: Text(people[uid] as String),
                    leading: Icon(done.contains(uid) ? Icons.check_circle : Icons.hourglass_empty),
                  ),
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
              ],
              if (phase == 'closed') ...<Widget>[
                const SizedBox(height: 18),
                Text(g['message'] as String, style: Theme.of(context).textTheme.titleLarge),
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

  Widget _task(_Map t, bool owner, _Map people, String me, bool active) {
    final shares = t['shares'] as _Map, counts = t['counts'] as _Map;
    if (t['starts'] is _Map) return _readingCard(t, owner, people, me, active);
    final goal = shares[me] as int? ?? 0;
    final count = counts[me] as int? ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(t['label'] as String, style: Theme.of(context).textTheme.titleMedium),
            if (owner)
              for (final uid in shares.keys) Text('${people[uid]} · ${counts[uid] ?? 0} / ${shares[uid]}'),
            if (goal > 0) ...<Widget>[
              Text(context.l10n.dhikrMyShare(goal, t['total'] as int)),
              Text(context.l10n.dhikrLeft(goal - count)),
              LinearProgressIndicator(value: count / goal),
              if (active && count < goal)
                FilledButton(onPressed: () => _count(t, count, goal), child: Text(context.l10n.dhikrOpenBeads)),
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
  const _Beads({required this.label, required this.total, required this.start, this.save, this.keep});
  final String label;
  final int total, start;
  final Future<void> Function(int)? save;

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

  Future<void> leave() async {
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
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final done = count == widget.total;
    final arabic = _arabic[widget.label];
    final reduced = MediaQuery.disableAnimationsOf(context);
    return PopScope<void>(
      canPop: widget.save == null || count == confirmed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(leave());
      },
      child: Scaffold(
        backgroundColor: const Color(0xfffaf6eb),
        appBar: AppBar(title: Text(l.dhikrMine)),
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
                  const SizedBox(height: 18),
                  SegmentedButton<int>(
                    segments: [
                      ButtonSegment<int>(value: 33, label: Text(l.dhikrBeads(33))),
                      const ButtonSegment<int>(value: 99, label: Text('99')),
                      const ButtonSegment<int>(value: 100, label: Text('100')),
                    ],
                    selected: {beads},
                    onSelectionChanged: (v) => setState(() => beads = v.first),
                  ),
                  const SizedBox(height: 12),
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
                  Text(
                    done ? l.dhikrReached : l.dhikrPull,
                    style: const TextStyle(color: _green, fontWeight: FontWeight.bold),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() => zoom = !zoom),
                    icon: Icon(zoom ? Icons.zoom_out : Icons.zoom_in),
                    label: Text(zoom ? l.dhikrZoomOut : l.dhikrZoomIn),
                  ),
                  if (!zoom) Text(l.dhikrTurn, style: const TextStyle(color: _green)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(l.dhikrVibrate, style: const TextStyle(color: _green)),
                      Switch(value: vibration, onChanged: (v) => setState(() => vibration = v)),
                      TextButton(onPressed: () => setState(() => yaw = 0), child: Text(l.dhikrCenter)),
                    ],
                  ),
                  if (failed) TextButton(onPressed: sync, child: Text(l.dhikrOffline)),
                  if (widget.save != null && !failed)
                    Text(l.dhikrSaved(confirmed), style: const TextStyle(color: _green)),
                  const SizedBox(height: 14),
                  FilledButton(onPressed: leave, child: Text(done ? l.dhikrFinish : l.dhikrBack)),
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
