import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/prefs/app_prefs.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../watch/presentation/watch_widgets.dart';
import '../application/mushaf_controllers.dart';

/// The Quran: the 114 surahs of the chosen reading (Hafs or Warsh, never mixed), each read and
/// listened to with a great reciter.
class MushafScreen extends ConsumerStatefulWidget {
  const MushafScreen({super.key});

  @override
  ConsumerState<MushafScreen> createState() => _MushafScreenState();
}

class _MushafScreenState extends ConsumerState<MushafScreen> {
  late String _riwaya = ref.read(appPrefsProvider).riwaya ?? 'hafs';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(Surah s, String q) {
    if (q.isEmpty) return true;
    final n = q.toLowerCase().replaceAll('-', ' ');
    return s.number.toString() == q || s.nameTranslit.toLowerCase().replaceAll('-', ' ').contains(n) ||
        s.nameAr.contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surahs = ref.watch(mushafSurahsProvider(_riwaya));
    final q = _search.text.trim();
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mushafTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          Text(l10n.mushafIntro, style: const TextStyle(color: NafarColors.textMuted)),
          const SizedBox(height: NafarSpacing.md),
          SegmentedButton<String>(
            key: const Key('mushaf-riwaya'),
            segments: const <ButtonSegment<String>>[
              ButtonSegment<String>(value: 'hafs', label: Text('Hafs')),
              ButtonSegment<String>(value: 'warsh', label: Text('Warsh')),
            ],
            selected: <String>{_riwaya},
            onSelectionChanged: (v) => setState(() => _riwaya = v.first),
          ),
          const SizedBox(height: NafarSpacing.md),
          TextField(
            key: const Key('mushaf-search'),
            controller: _search,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.mushafSearch),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: NafarSpacing.sm),
          surahs.when(
            data: (all) => Column(children: <Widget>[
              for (final s in all.where((s) => _matches(s, q)))
                ListTile(
                  key: Key('mushaf-surah-${s.number}'),
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: NafarColors.primary.withValues(alpha: 0.08),
                    child: Text('${s.number}', style: const TextStyle(color: NafarColors.primary)),
                  ),
                  title: Text(s.nameTranslit),
                  subtitle: Text(l10n.mushafVerses(s.ayahs)),
                  trailing: Text(s.nameAr,
                      textDirection: TextDirection.rtl,
                      style: const TextStyle(
                          fontFamily: NafarTypography.quranFamily,
                          fontFamilyFallback: NafarTypography.quranFallback,
                          fontSize: 20)),
                  onTap: () => context.push(Routes.mushafSurah(s.number, _riwaya)),
                ),
            ]),
            loading: () => const Padding(
                padding: EdgeInsets.all(NafarSpacing.xl), child: Center(child: CircularProgressIndicator())),
            error: (e, _) => WatchErrorText(e),
          ),
        ],
      ),
    );
  }
}
