import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/mushaf.dart';
import '../../../core/router/routes.dart';
import '../../quran_progress/application/progress_controller.dart';
import '../../quran_progress/data/progress_store.dart';
import 'dhikr.dart';

final coachProvider = ChangeNotifierProvider<Coach>((ref) => Coach());

class Coach extends ChangeNotifier {
  Coach([this.disk, this.key = '']) {
    final raw = disk?.getString(key);
    if (raw == null) return;
    final obj = jsonDecode(raw) as Map<String, dynamic>;
    minutes = obj['minutes'] as int;
    day = obj['day'] as String;
    mask = obj['mask'] as int;
    for (final e in (obj['items'] as Map<String, dynamic>).entries) {
      final row = (e.value as List<dynamic>).cast<int>();
      items[e.key] = (errors: row[0], streak: row[1], due: row[2]);
    }
  }
  final SharedPreferences? disk;
  final String key;
  int minutes = 10, mask = 0;
  String day = '';
  final items = <String, ({int errors, int streak, int due})>{};

  void save() {
    disk?.setString(
      key,
      jsonEncode(<String, Object>{
        'minutes': minutes,
        'mask': mask,
        'day': day,
        'items': items.map((k, v) => MapEntry(k, [v.errors, v.streak, v.due])),
      }),
    );
    notifyListeners();
  }

  void flag(Iterable<String> refs, DateTime now) {
    for (final k in refs.toSet()) {
      items[k] = (errors: (items[k]?.errors ?? 0) + 1, streak: 0, due: now.millisecondsSinceEpoch);
    }
    save();
  }

  void remember(String k, DateTime now) {
    final last = items[k];
    final streak = ((last?.streak ?? 0) + 1).clamp(1, 5).toInt();
    final next = DateTime(now.year, now.month, now.day + const [1, 3, 7, 14, 30][streak - 1]);
    items[k] = (errors: last?.errors ?? 0, streak: streak, due: next.millisecondsSinceEpoch);
    save();
  }

  List<String> due(DateTime now, Iterable<VerseRef> reviews) {
    final list = items.keys.where((k) => items[k]!.due <= now.millisecondsSinceEpoch).toList()
      ..sort((a, b) {
        final priority = items[b]!.errors.compareTo(items[a]!.errors);
        return priority != 0 ? priority : items[a]!.due.compareTo(items[b]!.due);
      });
    return <String>{...list, ...reviews.map(QuranProgress.keyOf).where((k) => !items.containsKey(k))}.toList();
  }

  int today(DateTime now) => day == dayOf(now) ? mask : 0;
  void toggle(int i, DateTime now) {
    mask = today(now) ^ (1 << i);
    day = dayOf(now);
    save();
  }
}

class Parcours extends ConsumerWidget {
  const Parcours({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(coachProvider);
    final p = ref.watch(progressProvider);
    final ctrl = ref.read(progressProvider.notifier);
    final now = DateTime.now();
    final queue = c.due(now, ctrl.dueToday);
    final tasks = [
      ('Lecture · ${c.minutes ~/ 2} min', Routes.quranBookAt(p.lastPage ?? 1)),
      ('Révision · ${c.minutes * 3 ~/ 10} min', Routes.memorize),
      ('Dhikr · ${c.minutes - c.minutes ~/ 2 - c.minutes * 3 ~/ 10} min', ''),
    ];
    final completed = c.today(now);
    return Scaffold(
      appBar: AppBar(title: const Text('Mon parcours')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Text('Mon rythme aujourd’hui', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              SegmentedButton<int>(
                segments: [
                  for (final m in [5, 10, 20]) ButtonSegment<int>(value: m, label: Text('$m min')),
                ],
                selected: {c.minutes},
                onSelectionChanged: (s) {
                  c.minutes = s.first;
                  c.save();
                },
              ),
              const SizedBox(height: 16),
              LinearProgressIndicator(value: [1, 2, 4].where((i) => completed & i != 0).length / 3),
              for (var i = 0; i < tasks.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Checkbox(
                    value: completed & (1 << i) != 0,
                    onChanged: (_) => c.toggle(i, DateTime.now()),
                  ),
                  title: Text(tasks[i].$1),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    if (i == 2) {
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DhikrScreen()));
                    } else if (i == 1 && queue.isNotEmpty) {
                      final v = QuranProgress.refOf(queue.first);
                      context.push(Routes.lesson(v.surah, first: v.verse));
                    } else {
                      context.push(tasks[i].$2);
                    }
                  },
                ),
              const Divider(),
              Text('Coach coranique · Hafs', style: Theme.of(context).textTheme.titleLarge),
              const Text(
                'Les versets signalés le plus souvent passent en premier. Après une récitation, ajoute les difficultés depuis le bilan.',
              ),
              if (queue.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Text('Aucune révision en retard.'),
                ),
              for (final k in queue.take(c.minutes ~/ 2))
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      children: [
                        ListTile(
                          title: Text('Sourate ${k.split(":").first} · verset ${k.split(":").last}'),
                          subtitle: Text('${c.items[k]?.errors ?? 0} difficulté(s) signalée(s)'),
                          trailing: const Icon(Icons.play_circle_outline),
                          onTap: () {
                            final v = QuranProgress.refOf(k);
                            context.push(Routes.lesson(v.surah, first: v.verse));
                          },
                        ),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: () => c.flag([k], DateTime.now()),
                              child: const Text('Encore difficile'),
                            ),
                            FilledButton(
                              onPressed: () {
                                c.remember(k, DateTime.now());
                                final v = QuranProgress.refOf(k);
                                if (p.entry(v) != null) ctrl.reviewed(v, remembered: true);
                              },
                              child: const Text('Mémorisé'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              if (c.items.isNotEmpty)
                ExpansionTile(
                  title: const Text('Historique et prochaines révisions'),
                  children: [
                    for (final e in c.items.entries)
                      ListTile(
                        title: Text('${e.key} · ${e.value.errors} difficulté(s)'),
                        subtitle: Text(dayOf(DateTime.fromMillisecondsSinceEpoch(e.value.due))),
                        trailing: IconButton(
                          tooltip: 'Retirer du coach',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            c.items.remove(e.key);
                            c.save();
                          },
                        ),
                      ),
                  ],
                ),
              ListTile(
                leading: const Icon(Icons.download_for_offline_outlined),
                title: const Text('Mes téléchargements'),
                subtitle: const Text('Préparer les lectures et écoutes hors connexion'),
                onTap: () => context.push(Routes.offline),
              ),
              Text(
                c.disk == null
                    ? 'Invité · suivi temporaire pour cette session.'
                    : 'Progression locale sur cet appareil, réservée à ton compte.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
