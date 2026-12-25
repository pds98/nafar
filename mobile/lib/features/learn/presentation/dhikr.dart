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
import '../../../core/models/mushaf.dart';
import '../../mushaf/data/mushaf_repository.dart';
import '../../watch/presentation/share_invite.dart';

part 'reading.dart';

typedef _Map = Map<String, dynamic>;
const _green = Color(0xff094934);
const _gold = Color(0xffe6be72);
const _states = <String, String>{'waiting': 'Invitations', 'active': 'En cours', 'closed': 'Terminé'};

void _notice(BuildContext context, Object e) {
  final message = e is DioException && e.response != null ? ApiException.from(e) : null;
  final text = message?.code == 'connect_profile_required'
      ? 'Crée ton profil dans Communauté pour rejoindre un groupe.'
      : (message?.code == 'invalid_step' ? message!.message : 'Action impossible. Vérifie le code ou la connexion.');
  ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(text)));
}

Future<String?> _prompt(BuildContext context, String label, {int limit = 90, String initial = ''}) async {
  var value = initial;
  return showDialog<String>(context: context, builder: (c) => AlertDialog(
    title: Text(label),
    content: TextFormField(autofocus: true, initialValue: initial, maxLength: limit,
      maxLines: limit > 100 ? 4 : 1, onChanged: (v) => value = v),
    actions: <Widget>[
      TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
      FilledButton(onPressed: () => Navigator.pop(c, value.trim()), child: const Text('Valider')),
    ],
  ));
}

Future<void> openDhikrCircle(BuildContext context, String id) async {
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _Circle(id)));
}

class DhikrScreen extends ConsumerStatefulWidget {
  const DhikrScreen({super.key, this.quran = false});
  final bool quran;
  @override
  ConsumerState<DhikrScreen> createState() => _DhikrScreenState();
}

class _DhikrScreenState extends ConsumerState<DhikrScreen> {
  List<_Map> groups = <_Map>[];
  bool loading = false;
  String? hint;

  @override
  void initState() {
    super.initState();
    unawaited(_list());
  }

  Future<void> _list() async {
    try {
      final result = await ref.read(dioProvider).get<List<dynamic>>('/dhikr');
      if (mounted) setState(() { groups = result.data!.cast<_Map>(); hint = null; });
    } on DioException catch (e) {
      if (mounted) setState(() => hint = e.response?.statusCode == 403
          ? 'Pour le groupe, crée ton profil dans Communauté.' : 'Groupes indisponibles. Le chapelet individuel reste accessible.');
    }
  }

  Future<void> _open(String id) async {
    await openDhikrCircle(context, id);
    if (mounted) await _list();
  }

  Future<void> _create(bool join) async {
    final value = await _prompt(context, join ? 'Code reçu du responsable' : 'Nom du groupe');
    if (!mounted || value == null || value.isEmpty) return;
    if (join && !RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$').hasMatch(value)) {
      _notice(context, 'code');
      return;
    }
    setState(() => loading = true);
    try {
      final r = await ref.read(dioProvider).post<_Map>(join ? '/dhikr/$value' : '/dhikr',
          data: join ? <String, dynamic>{'action':'join'} : <String, dynamic>{'name':value});
      if (mounted) await _open(r.data!['id'] as String);
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.quran ? 'Coran en groupe' : 'Chapelet et dhikr')),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620),
      child: RefreshIndicator(onRefresh: _list, child: ListView(
        physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(20),
        children: <Widget>[
          if (!widget.quran) Card(color: _green, child: Padding(padding: const EdgeInsets.all(20), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              const Icon(Icons.radio_button_checked, color: _gold, size: 44),
              const SizedBox(height: 12),
              const Text('À mon rythme', textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w600)),
              const SizedBox(height: 18),
              FilledButton(onPressed: () async {
                final f = await _formula(context, const <String, dynamic>{'me':'Moi'}, solo: true);
                if (!context.mounted || f == null) return;
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
                  _Beads(label: f.label, total: f.total, start: 0)));
              }, style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _green),
                child: const Text('Commencer seul')),
            ],
          ))),
          const SizedBox(height: 24),
          Text('En groupe', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(widget.quran ? 'Crée un groupe, invite les lecteurs, puis choisis Partager le Coran. Les groupes sont communs au dhikr et à la lecture.' : 'Partagez les répétitions à votre rythme. Les objectifs sont choisis par le groupe.'),
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: loading ? null : () => _create(false),
              icon: const Icon(Icons.group_add_outlined), label: const Text('Créer un groupe')),
          OutlinedButton(onPressed: loading ? null : () => _create(true), child: const Text('Rejoindre par code')),
          if (hint != null) TextButton(onPressed: _list, child: Text(hint!)),
          for (final g in groups) ListTile(
            title: Text(g['name'] as String), subtitle: Text(_states[g['phase']]!),
            trailing: const Icon(Icons.chevron_right), onTap: () => _open(g['id'] as String)),
        ],
      )),
    )),
  );
}

Map<String,int> dhikrShares(int total, Iterable<String> selected, int row) {
  final ids = selected.toSet().toList();
  if (ids.isEmpty || total < ids.length || total > 1000000) return <String,int>{};
  final base = total ~/ ids.length, extra = total % ids.length;
  return <String,int>{
    for (var i = 0; i < ids.length; i++)
      ids[i]: base + ((i - row) % ids.length < extra ? 1 : 0),
  };
}

String _division(int total, int n) {
  if (n == 0) return 'Sélectionne les personnes concernées.';
  if (total < n || total > 1000000) return 'Prévois au moins une répétition par personne et au plus 1 000 000 au total.';
  final base = total ~/ n, extra = total % n;
  return extra == 0
    ? '$total ÷ $n = $base par personne'
    : '$total ÷ $n · $extra × ${base + 1} et ${n - extra} × $base';
}

class _Plan {
  _Plan(this.label, this.total, this.ids, {this.unit = 'dhikr', this.first = 1, this.everyone = false});
  final bool everyone;
  final String unit;
  final int first;
  final String label;
  final int total;
  final List<String> ids;
  _Map get json => <String, dynamic>{'label':label,'total':total,'people':ids,'unit':unit,'first':first};
  _Plan resolve(_Map people) => everyone
      ? _Plan(label, total, people.keys.toList(), everyone: true) : this;
  String preview(_Map people, int row) {
    if (unit == 'dhikr') {
      final parts = dhikrShares(total, ids, row);
      return <String>[
        _division(total,ids.length),
        for (final e in parts.entries) '${people[e.key]} · ${e.value} fois',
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
  final chosen = initial?.ids.toSet() ?? people.keys.toSet();
  var label = initial?.label ?? 'Astaghfirullah';
  var total = initial?.total ?? 100;
  const suggestions = <String>['Astaghfirullah', 'Bismillahir Rahmanir Rahim', 'La ilaha illallah'];
  final preset = suggestions.contains(label) ? label : 'Autre';
  var custom = preset == 'Autre';
  return showDialog<_Plan>(context: context, builder: (c) => StatefulBuilder(builder: (c, redraw) {
    final parts = dhikrShares(total, people.keys.where(chosen.contains), row);
    return AlertDialog(
      title: Text(solo ? 'Mon chapelet' : 'Nouvelle formule'),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          DropdownButtonFormField<String>(initialValue: preset, isExpanded: true,
            items: <DropdownMenuItem<String>>[for (final s in [...suggestions, 'Autre'])
              DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => redraw(() { custom = v == 'Autre'; label = custom ? '' : v!; })),
          if (custom) TextFormField(key: const ValueKey<String>('custom'), initialValue: label, maxLength: 140,
            decoration: const InputDecoration(labelText: 'Invocation'), onChanged: (v) => redraw(() => label = v.trim())),
          TextFormField(key: const ValueKey<String>('total'), initialValue: total.toString(), keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Répétitions au total'),
            onChanged: (v) => redraw(() => total = int.tryParse(v) ?? 0)),
          if (!solo) ...<Widget>[
            const SizedBox(height: 12),
            Text('${chosen.length} sur ${people.length} participants concernés'),
            Text(_division(total,chosen.length), style: const TextStyle(fontWeight: FontWeight.bold)),
            if (chosen.length == people.length) const Text('Tous les membres, y compris ceux qui rejoignent avant validation.'),
            TextButton(onPressed: () => redraw(() {
              if (chosen.isEmpty) { chosen.addAll(people.keys); } else { chosen.clear(); }
            }), child: Text(chosen.isEmpty ? 'Tous' : 'Désélectionner')),
            for (final m in people.entries) CheckboxListTile(
              contentPadding: EdgeInsets.zero, title: Text(m.value as String),
              subtitle: parts.containsKey(m.key) ? Text('${parts[m.key]} fois') : null,
              value: chosen.contains(m.key), onChanged: (v) => redraw(() {
                if (v == true) { chosen.add(m.key); } else { chosen.remove(m.key); }
              })),
          ],
          if (solo && (total < chosen.length || total > 1000000)) const Text('De 1 par personne à 1 000 000 au total.'),
        ]),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
        FilledButton(onPressed: label.isEmpty || chosen.isEmpty || total < chosen.length || total > 1000000
            ? null : () => Navigator.pop(c, _Plan(label, total, people.keys.where(chosen.contains).toList(), everyone: !solo && chosen.length == people.length)),
            child: Text(solo ? 'Commencer' : 'Répartir')),
      ],
    );
  }));
}

class _Circle extends ConsumerStatefulWidget {
  const _Circle(this.id);
  final String id;
  @override
  ConsumerState<_Circle> createState() => _CircleState();
}

class _CircleState extends ConsumerState<_Circle> {
  String get path => '/dhikr/${widget.id}';
  _Map? group;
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Nouvelle confirmation · $done terminées')));
      }
      confirmations = done;
      setState(() { group = data; failed = false; });
    } on DioException {
      if (mounted && revision == stamp) setState(() => failed = true);
    } finally { reading = false; }
  }

  Future<void> _edit(String action, [_Map? more]) async {
    if (pending) return;
    revision++;
    setState(() => pending = true);
    try {
      final result = await ref.read(dioProvider).post<_Map>(path,
        data: <String, dynamic>{'action': action, ...?more});
      if (mounted) setState(() { group = result.data; failed = false; });
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally { if (mounted) setState(() => pending = false); }
  }

  Future<void> _count(_Map task, int start, int total) async {
    final dio = ref.read(dioProvider);
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _Beads(
      label: task['label'] as String, total: total, start: start,
      save: (count) async {
        await dio.post<Object?>(path, data: <String, dynamic>{
          'action': 'count', 'index': task['index'], 'count': count,
        });
      },
    )));
    if (mounted) await _load();
  }

  Future<void> _voice() async {
    final bytes = await showDialog<Uint8List>(context: context, barrierDismissible: false,
      builder: (_) => const _RecordNote());
    if (!mounted || bytes == null) return;
    setState(() => pending = true);
    try {
      await ref.read(dioProvider).put<Object?>('$path/voice', data: bytes,
        options: Options(contentType: 'application/octet-stream'));
    } on DioException catch (e) {
      if (mounted) _notice(context, e);
    } finally {
      if (mounted) { setState(() => pending = false); await _load(); }
    }
  }

  Future<void> _listen() async {
    try {
      final audio = player ??= AudioPlayer();
      if (audio.playing) { await audio.stop(); return; }
      final response = await ref.read(dioProvider).get<List<int>>('$path/voice',
          options: Options(responseType: ResponseType.bytes));
      if (!mounted) return;
      final source = Uri.dataFromBytes(response.data!, mimeType: 'audio/wav');
      await audio.setAudioSource(AudioSource.uri(source));
      if (mounted) { await audio.play(); await audio.stop(); }
    } on Object catch (e) {
      if (mounted) _notice(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = group;
    if (g == null) return Scaffold(appBar: AppBar(), body: Center(child: failed ?
      TextButton(onPressed: _load, child: const Text('Réessayer')) : const CircularProgressIndicator()));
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
      appBar: AppBar(title: Text(g['name'] as String), actions: <Widget>[
        IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: 'Actualiser'),
      ]),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(padding: const EdgeInsets.all(18), children: <Widget>[
          Text('${_states[phase]} · ${people.length} membres', style: Theme.of(context).textTheme.titleLarge),
          if (failed) const Text('Actualisation interrompue. Réessaie.'),
          if (pending) const LinearProgressIndicator(),
          if (phase == 'waiting') ...<Widget>[
            const SizedBox(height: 8),
            Text(people.values.join(' · ')),
            if (owner) ...<Widget>[
              const SizedBox(height: 16),
              const Text('Partage ce code en privé. Toute personne avec le code peut entrer avant le lancement.'),
              SelectableText(widget.id),
              OutlinedButton.icon(icon: const Icon(Icons.share_outlined), label: const Text('Inviter'),
                onPressed: () => shareText(context, <String?>[
                  "NAFAR · ${g['name']}", 'Apprendre l’islam → Chapelet et dhikr → Rejoindre par code', widget.id])),
              for (var i = 0; i < plans.length; i++) Card(child: ListTile(
                title: Text('${resolved[i].label} · ${resolved[i].total}'),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(resolved[i].preview(people,i)),
                  if (resolved[i].unit == 'dhikr') TextButton.icon(
                    icon: const Icon(Icons.edit_outlined), label: const Text('Modifier'),
                    onPressed: pending ? null : () async {
                      final f = await _formula(context,people,row:i,initial:resolved[i]);
                      if (mounted && f != null) setState(() => plans[i] = f);
                    }),
                ]),
                trailing: IconButton(icon: const Icon(Icons.remove_circle_outline),
                    onPressed: pending ? null : () => setState(() => plans.removeAt(i))))),
              if (plans.isEmpty) OutlinedButton.icon(icon: const Icon(Icons.menu_book),
                label: const Text('Partager le Coran'), onPressed: pending ? null : () async {
                  final f = await _reading(context, people);
                  if (mounted && f != null) setState(() => plans.add(f));
                }),
              if (plans.isEmpty || plans.first.unit == 'dhikr')
              OutlinedButton(onPressed: pending ? null : () async {
                final f = await _formula(context, people, row: plans.length);
                if (f != null && mounted) setState(() => plans.add(f));
              }, child: const Text('Ajouter une formule')),
              if (resolved.any((p) => p.everyone))
                const Text('Toutes les personnes inscrites sont incluses pour les formules où tout le groupe a été sélectionné.'),
              FilledButton(onPressed: pending || invalid || plans.isEmpty ? null : () =>
                  _edit('launch', <String, dynamic>{'formulas': resolved.map((p) => p.json).toList(),
                    'roster': people.keys.toList()}),
                child: const Text('Valider la répartition et fermer les invitations')),
            ] else const Text('Le responsable prépare la répartition.'),
          ],
          for (final t in tasks) _task(t, owner, people, me, phase == 'active'),
          if (phase == 'active' && mine.isNotEmpty)
            FilledButton(onPressed: !ready || done.contains(me) || pending ? null : () => _edit('done'),
              child: Text(done.contains(me) ? 'Participation confirmée' : 'J’ai terminé')),
          if (phase == 'active' && !owner && mine.isEmpty) const Text('Aucune part attribuée.'),
          if (owner && phase == 'active') ...<Widget>[
            Text('Confirmations · ${done.length} / ${assigned.length}'),
            for (final uid in assigned) ListTile(title: Text(people[uid] as String),
               leading: Icon(done.contains(uid) ? Icons.check_circle : Icons.hourglass_empty)),
            FilledButton(onPressed: pending || !assigned.every(done.contains) ? null : () async {
              final msg = await _prompt(context, 'Message de clôture', initial: 'Merci à tous.', limit: 800);
              if (mounted && msg != null) await _edit('close', <String, dynamic>{'message': msg});
            }, child: const Text('Clôturer et remercier')),
          ],
          if (phase == 'closed') ...<Widget>[
            const SizedBox(height: 18),
            Text(g['message'] as String, style: Theme.of(context).textTheme.titleLarge),
            if (g['voice'] == true)
              OutlinedButton.icon(icon: const Icon(Icons.volume_up), onPressed: _listen,
                  label: const Text('Écouter ou arrêter le message')),
            if (owner && g['voice'] != true) FilledButton.icon(icon: const Icon(Icons.mic_none),
                label: const Text('Ajouter un vocal'), onPressed: pending ? null : _voice),
          ],
        ]),
      )),
    );
  }

  Widget _readingCard(_Map t, bool owner, _Map people, String me, bool active) {
    final starts = t['starts'] as _Map, shares = t['shares'] as _Map, counts = t['counts'] as _Map;
    final unit = t['unit'] as String;
    final amount = shares[me] as int? ?? 0, done = counts[me] as int? ?? 0;
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        if (owner) for (final uid in starts.keys)
          Text('${people[uid]} · ${rangeText(unit, starts[uid] as int, shares[uid] as int)} · ${counts[uid] ?? 0}/${shares[uid]}'),
        if (amount > 0) ...<Widget>[
          Text('Ma lecture · ${rangeText(unit, starts[me] as int, amount)}'),
          LinearProgressIndicator(value: done / amount),
          if (active && done < amount) FilledButton(onPressed: pending ? null : () async {
            final start = (starts[me] as int) + done;
            final n = unit == 'verse' ? math.min(10, amount - done) : 1;
            final ok = await Navigator.of(context).push(MaterialPageRoute<bool>(
              builder: (_) => _Reader(unit, start, n)));
            if (ok == true && mounted) await _edit('count', <String,dynamic>{
              'index':t['index'], 'count':done + n});
          }, child: Text('Lire · $done / $amount')),
        ],
      ])));
  }

  Widget _task(_Map t, bool owner, _Map people, String me, bool active) {
    final shares = t['shares'] as _Map, counts = t['counts'] as _Map;
    if (t['starts'] is _Map) return _readingCard(t, owner, people, me, active);
    final goal = shares[me] as int? ?? 0;
    final count = counts[me] as int? ?? 0;
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Text(t['label'] as String, style: Theme.of(context).textTheme.titleMedium),
        if (owner) for (final uid in shares.keys)
          Text('${people[uid]} · ${counts[uid] ?? 0} / ${shares[uid]}'),
        if (goal > 0) ...<Widget>[
          Text('Ma part · $goal fois sur ${t['total']} au total'),
          Text('Il me reste ${goal - count} répétitions'),
          LinearProgressIndicator(value: count / goal),
          if (active && count < goal) FilledButton(onPressed: () => _count(t, count, goal),
            child: const Text('Ouvrir mon chapelet')),
        ],
      ],
    )));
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
  String? issue;
  int seconds = 0;

  Future<void> start() async {
    setState(() { busy = true; issue = null; });
    try {
      if (!await mic.hasPermission()) throw StateError('permission');
      if (!mounted) return;
      final stream = await mic.startStream(const RecordConfig(
          encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1));
      if (!mounted) { await mic.stop(); return; }
      bytes.clear();
      active = true;
      seconds = 0;
      sub = stream.listen((b) {
        final left = 960000 - bytes.length;
        if (left > 0) bytes.add(b.length > left ? b.sublist(0, left) : b);
      }, onError: (Object _) { unawaited(stop()); });
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => seconds++);
        if (seconds >= 30) unawaited(stop());
      });
    } on Object {
      issue = 'Micro indisponible. Vérifie les autorisations.';
    } finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> stop() async {
    if (!active || busy) return;
    timer?.cancel();
    busy = true;
    try {
      await mic.stop();
      await sub?.cancel();
      if (bytes.length < 3200) issue = 'Vocal trop court.';
    } on Object {
      issue = 'Enregistrement interrompu.';
    } finally {
      if (mounted) setState(() { active = false; busy = false; });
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
    title: const Text('Vocal de clôture'),
    content: Text(issue ?? 'Message conservé pour les membres du groupe. $seconds / 30 s'),
    actions: <Widget>[
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      TextButton(onPressed: busy ? null : active ? stop : start,
          child: Text(active ? 'Arrêter' : 'Enregistrer')),
      if (!active && !busy && issue == null && bytes.length >= 3200)
        FilledButton(onPressed: () => Navigator.pop(context, bytes.takeBytes()), child: const Text('Envoyer')),
    ],
  );
}

class _Beads extends StatefulWidget {
  const _Beads({required this.label, required this.total, required this.start, this.save});
  final String label;
  final int total, start;
  final Future<void> Function(int)? save;
  @override
  State<_Beads> createState() => _BeadsState();
}

class _BeadsState extends State<_Beads> {
  late int count = widget.start;
  late int confirmed = widget.start;
  Timer? timer;
  bool syncing = false, failed = false, exiting = false;
  double drag = 0;
  bool advanced = false;
  double pull = 0;

  void tick() {
    if (count >= widget.total || exiting) return;
    setState(() => count++);
    unawaited(HapticFeedback.selectionClick());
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
    } on Object { failed = true; }
    finally {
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
      final discard = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: const Text('Envoi en attente'),
        content: Text('Seules $confirmed répétitions sont confirmées. Quitter malgré tout ?'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Rester')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Quitter')),
        ],
      ));
      if (!mounted || discard != true) { exiting = false; return; }
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() { timer?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final done = count == widget.total;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return PopScope<void>(
      canPop: widget.save == null || count == confirmed,
      onPopInvokedWithResult: (popped, _) { if (!popped) unawaited(leave()); },
      child: Scaffold(
        backgroundColor: const Color(0xfffaf6eb),
        appBar: AppBar(title: const Text('Mon chapelet')),
        body: SafeArea(child: Center(child: SingleChildScrollView(child: Column(children: <Widget>[
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text(widget.label,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, color: _green))),
          const SizedBox(height: 18),
          Semantics(button: true, label: 'Ajouter une répétition', value: '$count / ${widget.total}',
            onTap: tick, child: GestureDetector(
              key: const Key('dhikr-beads'), behavior: HitTestBehavior.opaque,
              onTap: tick,
              onVerticalDragStart: (_) { drag = 0; advanced = false; },
              onVerticalDragUpdate: (event) {
                if (advanced || done || exiting) return;
                drag += event.delta.dy;
                setState(() => pull = reduced ? 0.0 : (drag.abs() / 32).clamp(0.0, 1.0).toDouble());
                if (drag.abs() >= 24) { advanced = true; pull = 0; tick(); }
              },
              onVerticalDragCancel: () => setState(() => pull = 0),
              onVerticalDragEnd: (_) => setState(() => pull = 0),
              child: SizedBox.square(dimension: math.min(MediaQuery.sizeOf(context).width - 32, 340.0),
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: count + pull),
                  duration: reduced ? Duration.zero : Duration(milliseconds: pull > 0 ? 36 : 175),
                  curve: Curves.easeOutCubic,
                  builder: (_, value, child) => Stack(alignment: Alignment.center, children: <Widget>[
                    Positioned.fill(child: ClipOval(child: Image.asset('assets/nafar/06-chapelet.webp',fit:BoxFit.cover))),
                    const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
                      shape: BoxShape.circle,color: Color(0xc5072126)))),
                    Positioned.fill(child: CustomPaint(painter: _Rosary(value))),
                    if(child!=null) child,
                  ]),
                  child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    Text('$count', style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w600, color: Colors.white)),
                    Text('/ ${widget.total}', style: const TextStyle(color: Colors.white, fontSize: 18)),
                  ])),
                ),
              ),
            ),
          ),
          Text(done ? 'Objectif atteint' : 'Touche ou fais glisser une perle',
              style: const TextStyle(color: _green)),
          if (failed) TextButton(onPressed: sync, child: const Text('Connexion interrompue · Réessayer')),
          if (widget.save != null && !failed) Text('$confirmed confirmées', style: const TextStyle(color: _green)),
          const SizedBox(height: 14),
          FilledButton(onPressed: leave, child: Text(done ? 'Terminer' : 'Retour')),
        ])))),
      ),
    );
  }
}

/// Project the beads along a tilted loop, with shadows and a moving highlight.
class _Rosary extends CustomPainter {
  const _Rosary(this.position);
  final double position;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.width * 0.41;
    canvas.drawOval(Rect.fromCenter(center: center, width: 2 * r, height: 1.84 * r),
        Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = _gold);
    for (var i = 0; i < 33; i++) {
      final a = (i + position) * 2 * math.pi / 33 + math.pi / 2;
      final depth = math.sin(a);
      final point = center + Offset(math.cos(a) * r, depth * r * 0.92);
      final radius = r * (0.078 + 0.009 * depth);
      canvas.drawCircle(point + const Offset(1, 3), radius, Paint()
        ..color = const Color(0x3508221c)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
      final colors = i % 11 == 0
          ? const [Color(0xfffff5c2), _gold, Color(0xff82531b)]
          : const [Color(0xffdcf9cc), Color(0xff31846b), Color(0xff01251f)];
      canvas.drawCircle(point, radius, Paint()..shader = RadialGradient(
          colors: colors, center: const Alignment(-0.42, -0.5), radius: 0.8,
          stops: const [0, 0.34, 1]).createShader(Rect.fromCircle(center: point, radius: radius)));
      canvas.drawCircle(point + Offset(-radius*.31,-radius*.44),radius*.13,
          Paint()..color = const Color(0xbaffffff));
    }
  }
  @override
  bool shouldRepaint(_Rosary oldDelegate) => position != oldDelegate.position;
}
