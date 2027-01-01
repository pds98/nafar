import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../data/waxtaan.dart';
import 'learn_widgets.dart';

/// Opens public talks on YouTube (the app keeps no copy). Replaceable in tests.
typedef LinkOpener = Future<bool> Function(Uri url);

Future<bool> openExternal(Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);

/// Waxtaan: the talks of Serigne Sam Mbaye, Oustaz Alioune Sall and others, by speaker or by theme.
class WaxtaanScreen extends StatelessWidget {
  const WaxtaanScreen({super.key, this.open = openExternal});

  final LinkOpener open;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.learnWaxtaanTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          Text(l10n.learnWaxtaanSubtitle, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: NafarSpacing.xs),
          Text(l10n.learnWaxtaanIntro, style: const TextStyle(color: NafarColors.textMuted)),
          const SizedBox(height: NafarSpacing.lg),
          for (final s in waxtaanSpeakers)
            LearnTile(
              key: Key('waxtaan-${s.name}'),
              icon: Icons.record_voice_over_outlined,
              title: s.name,
              subtitle: s.subtitle ?? '',
              trailing: const Icon(Icons.open_in_new, size: 20, color: NafarColors.textMuted),
              onTap: () => open(s.url),
            ),
          LearnHeading(l10n.learnWaxtaanThemes),
          Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.sm, children: <Widget>[
            for (final t in waxtaanThemes)
              ActionChip(
                key: Key('waxtaan-theme-${t.query}'),
                avatar: const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(waxtaanThemeLabel(t, learnLang(context))),
                onPressed: () => open(youtubeSearch(t.query)),
              ),
          ]),
          const SizedBox(height: NafarSpacing.xl),
          LearnNote(l10n.learnWaxtaanSource, icon: Icons.public),
        ],
      ),
    );
  }
}
