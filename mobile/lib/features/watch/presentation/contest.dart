import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';

typedef _Map = Map<String, dynamic>;

final _round = StreamProvider.autoDispose.family<_Map, String>((ref, id) {
  final dio = ref.watch(dioProvider);
  final events = StreamController<_Map>();
  var fetching = false;
  Future<void> read() async {
    if (fetching || events.isClosed) return;
    fetching = true;
    try {
      final result = await dio.get<_Map>('/recitals/$id/contest');
      if (!events.isClosed && result.data != null) events.add(result.data!);
    } on Object catch (e) {
      if (!events.isClosed) events.addError(e);
    } finally {
      fetching = false;
    }
  }

  unawaited(read());
  final timer = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(read()));
  ref.onDispose(() {
    timer.cancel();
    unawaited(events.close());
  });
  return events.stream;
});

const _phases = <String, String>{
  'idle': 'Concours en direct',
  'inviting': 'Invitations en cours',
  'performing': 'Passages en cours',
  'finished': 'Passages terminés',
  'voting': 'Vote ouvert',
  'closed': 'Votes clos',
  'winner': 'Résultat',
  'cancelled': 'Concours annulé',
};

class ContestBanner extends ConsumerWidget {
  const ContestBanner(this.id, {required this.staff, super.key});
  final String id;
  final bool staff;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(_round(id)).valueOrNull;
    final phase = s?['phase'] as String? ?? 'idle';
    if (!staff && (phase == 'idle' || phase == 'cancelled')) return const SizedBox.shrink();
    final winner = s?['winner'] as String?;
    final people = s?['members'] as _Map? ?? <String, dynamic>{};
    final title = winner != null ? 'Gagnant · ${people[winner]}'
        : s?['voted'] == true && phase == 'voting' ? 'Vote enregistré' : _phases[phase]!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Semantics(liveRegion: true, child: FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: const Color(0xffefd18c),
            foregroundColor: const Color(0xff14291f), minimumSize: const Size(0, 42)),
        icon: const Icon(Icons.emoji_events_outlined, size: 20),
        label: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        onPressed: () => showModalBottomSheet<void>(
          context: context, useSafeArea: true, isScrollControlled: true, showDragHandle: true,
          builder: (_) => _Desk(id),
        ),
      )),
    );
  }
}

class _Desk extends ConsumerStatefulWidget {
  const _Desk(this.id);
  final String id;

  @override
  ConsumerState<_Desk> createState() => _DeskState();
}

class _DeskState extends ConsumerState<_Desk> {
  final selected = <String>{};
  final comment = TextEditingController();
  List<_Map>? audience;
  String? candidate, error;
  int score = 5;
  bool busy = false;
  String get base => '/recitals/${widget.id}';

  @override
  void dispose() {
    comment.dispose();
    super.dispose();
  }

  Future<void> act(String action, [_Map? extra]) async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try {
      final dio = ref.read(dioProvider);
      if (action == 'audience') {
        final rows = (await dio.get<List<dynamic>>('$base/audience')).data!;
        if (!mounted) return;
        audience = rows.cast<_Map>().where((m) =>
          m['seat'] == 'seated' && m['has_profile'] == true && m['is_moderator'] != true).toList();
        selected.removeWhere((id) => !audience!.any((m) => m['user_id'] == id));
      } else {
        await dio.post<Object?>('$base/contest', data: <String, dynamic>{'action': action, ...?extra, if (action == 'vote') 'comment': comment.text});
        if (!mounted) return;
        ref.invalidate(_round(widget.id));
        selected.clear();
        audience = null;
        candidate = null;
        comment.clear();
        if (action == 'invite' || action == 'start' || action == 'winner' || action == 'vote') {
          Navigator.pop(context);
        }
      }
    } on DioException catch (e) {
      error = e.response == null ? 'Connexion indisponible. Réessaie.' : ApiException.from(e).message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(String name, String id) async {
    final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text('Annoncer $name ?'), content: const Text('Le résultat sera visible dans le direct.'),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Annoncer')),
      ],
    ));
    if (mounted && yes == true) await act('winner', <String, dynamic>{'candidate': id});
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_round(widget.id));
    final s = state.valueOrNull;
    if (s == null) {
      return SafeArea(child: Padding(padding: const EdgeInsets.all(24),
        child: state.hasError ? TextButton(onPressed: () => ref.invalidate(_round(widget.id)),
          child: const Text('Concours indisponible · Réessayer')) : const LinearProgressIndicator()));
    }
    final phase = s['phase'] as String;
    final staff = s['staff'] == true;
    final members = s['members'] as _Map;
    final totals = s['totals'] as _Map? ?? <String, dynamic>{};
    final choose = phase == 'voting' && s['eligible'] == true && s['voted'] != true;
    final accepted = s['accepted'] as List<dynamic>? ?? const <dynamic>[];
    Widget button(String label, String action, {bool enabled = true, _Map? data}) =>
      FilledButton(onPressed: busy || !enabled ? null : () => act(action, data), child: Text(label));
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(child: Padding(padding: EdgeInsets.only(bottom: keyboard),
      child: SizedBox(height: MediaQuery.sizeOf(context).height * 0.72,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: <Widget>[
          Text(_phases[phase]!, style: Theme.of(context).textTheme.headlineSmall),
          const Text('Les lumières sont des encouragements. Un vote par spectateur. Le responsable annonce le gagnant.'),
          if (busy) const LinearProgressIndicator(),
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (staff && const ['idle', 'cancelled', 'winner'].contains(phase)) ...<Widget>[
            const SizedBox(height: 12),
            const Text('Invite d’abord tes proches dans le direct. Choisis ensuite de 2 à 8 adultes présents. '
                'Chaque invité accepte sur son appareil et contrôle son micro et sa caméra.'),
            button('Voir le public et inviter', 'audience'),
            if (audience != null) ...<Widget>[
              if (audience!.isEmpty) const Text('Aucun membre du public avec profil communautaire.'),
              for (final m in audience!)
                CheckboxListTile(
                  title: Text(m['display_name'] as String),
                  subtitle: Text(m['online'] == true ? 'En ligne' : 'Place réservée'),
                  value: selected.contains(m['user_id']),
                  onChanged: busy ? null : (v) => setState(() {
                    final id = m['user_id'] as String;
                    if (v == true && selected.length < 8) { selected.add(id); } else { selected.remove(id); }
                  }),
                ),
              button('Inviter (${selected.length})', 'invite', enabled: selected.length >= 2,
                data: <String, dynamic>{'ids': selected.toList()}),
            ],
          ],
          for (final e in members.entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.value as String),
              leading: Icon(s['winner'] == e.key ? Icons.emoji_events :
                choose && candidate == e.key ? Icons.check_circle : Icons.person_outline),
              selected: s['winner'] == e.key || (choose && candidate == e.key),
              onTap: choose ? () => setState(() => candidate = e.key) : null,
              subtitle: phase == 'inviting' ? Text(accepted.contains(e.key) ? 'Accepté' : 'En attente')
                : staff && s['totals'] != null ? Text("${(totals[e.key] as _Map?)?['votes'] ?? 0} votes · "
                    "${(totals[e.key] as _Map?)?['average'] ?? '—'}/5") : null,
              trailing: staff && phase == 'closed' ? TextButton(onPressed: busy ? null :
                () => confirm(e.value as String, e.key), child: const Text('Choisir')) : null,
            ),
          if (choose) ...<Widget>[
            Text('Note · $score / 5'),
            Slider(min: 1, max: 5, divisions: 4, value: score.toDouble(),
              onChanged: (v) => setState(() => score = v.round())),
            TextField(controller: comment, maxLength: 300,
              decoration: const InputDecoration(labelText: 'Commentaire privé au responsable')),
            button('Confirmer mon vote', 'vote', enabled: candidate != null,
              data: <String, dynamic>{'candidate': candidate, 'score': score}),
          ],
          if (s['voted'] == true) const Text('Ton vote est enregistré.'),
          if (staff) ...<Widget>[
            if (phase == 'inviting') button('Démarrer avec les invités ayant accepté', 'start', enabled: accepted.length >= 2),
            if (phase == 'performing') button('Terminer les passages et garder le direct', 'finish'),
            if (phase == 'finished') button('Ouvrir les votes', 'open'),
            if (phase == 'voting') button('Clore les votes', 'close'),
            for (final c in (s['comments'] as List<dynamic>? ?? const <dynamic>[]).cast<_Map>())
              ListTile(title: Text(c['text'] as String), subtitle: Text(members[c['id']] as String)),
            if (const ['inviting','performing','finished'].contains(phase))
              TextButton(onPressed: busy ? null : () => act('cancel'), child: const Text('Annuler le concours')),
          ],
        ]),
      ),
    ));
  }
}
