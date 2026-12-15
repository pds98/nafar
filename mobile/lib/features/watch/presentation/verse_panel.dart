import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import 'watch_widgets.dart';

/// Arabic verse number between ornate brackets, e.g. ﴿٣﴾.
String verseMark(int n) {
  const digits = '٠١٢٣٤٥٦٧٨٩';
  final ar = n.toString().split('').map((d) => digits[int.parse(d)]).join();
  return '﴿$ar﴾';
}

const _quranOnDark = TextStyle(
  fontFamily: NafarTypography.quranFamily,
  fontFamilyFallback: NafarTypography.quranFallback,
  color: NafarBrand.ivory,
  fontSize: 22,
  height: 1.9,
  shadows: <Shadow>[Shadow(blurRadius: 10, color: Color(0xB3000000))],
);

/// Under a recitation: the first verse in Arabic (verified text, never cut) and its meaning.
/// A tap opens every verse of the passage. Nothing for Warsh but a short note: Hafs text is never
/// shown under a Warsh recitation.
class VerseStrip extends ConsumerWidget {
  const VerseStrip({super.key, required this.clip});

  final WatchClip clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = Localizations.localeOf(context).languageCode;
    final key = verseKeyOf(clip, lang);
    if (key == null) return const SizedBox.shrink();
    if (clip.riwaya != 'hafs') {
      return Padding(
        padding: const EdgeInsets.only(bottom: NafarSpacing.sm),
        child: GlassChip(context.l10n.versesWarshSoon, icon: Icons.menu_book_outlined),
      );
    }
    final passage = ref.watch(clipVersesProvider(key)).valueOrNull;
    if (passage == null || passage.verses.isEmpty) return const SizedBox.shrink();
    final v = passage.verses.first;
    return GestureDetector(
      key: const Key('clip-verses'),
      onTap: () => showVersesSheet(context, passage),
      child: Container(
        margin: const EdgeInsets.only(bottom: NafarSpacing.sm),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        decoration: BoxDecoration(
          color: const Color(0x66050F15),
          borderRadius: BorderRadius.circular(NafarRadius.control),
          border: Border.all(color: const Color(0x33C9A45C)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 96),
            child: SingleChildScrollView(
              child: Text('${v.text} ${verseMark(v.number)}',
                  textDirection: TextDirection.rtl, textAlign: TextAlign.right, style: _quranOnDark),
            ),
          ),
          if (v.translation != null)
            Text(v.translation!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: NafarColors.onStage, fontSize: 13, height: 1.35)),
          const SizedBox(height: 4),
          Row(children: <Widget>[
            const Icon(Icons.menu_book_outlined, size: 14, color: NafarBrand.gold),
            const SizedBox(width: 6),
            Text(context.l10n.versesAll(passage.verses.length),
                style: const TextStyle(color: NafarBrand.gold, fontSize: 12, fontWeight: FontWeight.w800)),
          ]),
        ]),
      ),
    );
  }
}

Future<void> showVersesSheet(BuildContext context, VersePassage passage) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (_, scroll) => ListView(
          key: const Key('verses-sheet'),
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.xxl),
          children: <Widget>[
            Text(passage.nameAr,
                textAlign: TextAlign.center,
                textDirection: TextDirection.rtl,
                style: NafarTypography.quranVerse.copyWith(fontSize: 30, color: NafarBrand.emerald)),
            Text('${passage.surah}. ${passage.nameTranslit}',
                textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: NafarSpacing.lg),
            for (final v in passage.verses) ...<Widget>[
              Text('${v.text} ${verseMark(v.number)}',
                  textDirection: TextDirection.rtl,
                  textAlign: TextAlign.right,
                  style: NafarTypography.quranVerse.copyWith(fontSize: 24, color: NafarColors.text)),
              if (v.translation != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: NafarSpacing.md),
                  child: Text('${v.number}. ${v.translation}', style: Theme.of(ctx).textTheme.bodyMedium),
                ),
              const Divider(height: NafarSpacing.lg),
            ],
            Text(ctx.l10n.versesSource(passage.source),
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: NafarColors.textMuted)),
          ],
        ),
      ),
    );
