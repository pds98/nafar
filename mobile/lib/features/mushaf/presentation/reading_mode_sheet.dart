import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../application/reading_mode.dart';

/// The five ways to read: Arabic, Arabic + translation, translation, phonetic, or all three.
Future<void> showReadingModeSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _ReadingModeSheet(),
    );

class _ReadingModeSheet extends ConsumerWidget {
  const _ReadingModeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final prefs = ref.watch(readingModeProvider);
    final ctrl = ref.read(readingModeProvider.notifier);
    (String, String, IconData) info(QuranReadingMode m) => switch (m) {
          QuranReadingMode.arabic => (l10n.readingModeArabic, l10n.readingModeArabicHint, Icons.menu_book_outlined),
          QuranReadingMode.arabicMeaning =>
            (l10n.readingModeArabicMeaning, l10n.readingModeArabicMeaningHint, Icons.translate),
          QuranReadingMode.meaning => (l10n.readingModeMeaning, l10n.readingModeMeaningHint, Icons.notes),
          QuranReadingMode.phonetic =>
            (l10n.readingModePhonetic, l10n.readingModePhoneticHint, Icons.record_voice_over_outlined),
          QuranReadingMode.all => (l10n.readingModeAll, l10n.readingModeAllHint, Icons.layers_outlined),
        };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(l10n.readingModeTitle, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: NafarSpacing.md),
          for (final m in QuranReadingMode.values)
            Padding(
              padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
              child: Material(
                color: prefs.mode == m ? NafarColors.primary.withValues(alpha: 0.1) : Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(NafarRadius.card),
                  side: BorderSide(color: prefs.mode == m ? NafarColors.primary : NafarColors.primary.withValues(alpha: 0.15)),
                ),
                child: ListTile(
                  key: Key('reading-mode-${m.name}'),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NafarRadius.card)),
                  leading: Icon(info(m).$3, color: NafarColors.primary),
                  title: Text(info(m).$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(info(m).$2),
                  trailing: prefs.mode == m ? const Icon(Icons.check_circle, color: NafarColors.primary) : null,
                  onTap: () {
                    ctrl.choose(m);
                    Navigator.of(context).pop();
                  },
                ),
              ),
            ),
          SwitchListTile(
            key: const Key('reading-mode-ask'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.readingModeAsk),
            value: prefs.askEachTime,
            onChanged: ctrl.setAskEachTime,
          ),
        ]),
      ),
    );
  }
}

/// App bar button that reopens the choice.
class ReadingModeButton extends StatelessWidget {
  const ReadingModeButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        key: const Key('reading-mode-button'),
        tooltip: context.l10n.readingModeChange,
        icon: const Icon(Icons.chrome_reader_mode_outlined),
        onPressed: () => showReadingModeSheet(context),
      );
}
