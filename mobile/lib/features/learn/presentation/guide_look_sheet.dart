import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../application/guide_look.dart';

const _toneColors = <SkinTone, Color>{
  SkinTone.light: Color(0xFFE2B48C),
  SkinTone.medium: Color(0xFFA86B45),
  SkinTone.dark: Color(0xFF5A3522),
};

/// App bar button that opens the figure chooser (man or woman, skin tone).
class GuideLookButton extends ConsumerWidget {
  const GuideLookButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = ref.watch(guideLookProvider);
    return IconButton(
      key: const Key('guide-look'),
      tooltip: context.l10n.lookTitle,
      onPressed: () => showGuideLookSheet(context),
      icon: Stack(clipBehavior: Clip.none, children: <Widget>[
        Icon(look.gender == FigureGender.woman ? Icons.face_3_outlined : Icons.face_outlined),
        Positioned(
          right: -2,
          bottom: -2,
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: _toneColors[look.tone],
              shape: BoxShape.circle,
              border: Border.all(color: NafarColors.stage, width: 1.5),
            ),
          ),
        ),
      ]),
    );
  }
}

Future<void> showGuideLookSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      backgroundColor: NafarColors.stageSurface,
      showDragHandle: true,
      builder: (_) => const _LookSheet(),
    );

class _LookSheet extends ConsumerWidget {
  const _LookSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final look = ref.watch(guideLookProvider);
    final ctl = ref.read(guideLookProvider.notifier);
    Widget gender(FigureGender g, String label, IconData icon) {
      final selected = look.gender == g;
      return Expanded(
        child: ChoiceChip(
          key: Key('look-${g.name}'),
          selected: selected,
          showCheckmark: false,
          avatar: Icon(icon, size: 18, color: selected ? NafarBrand.navy : NafarColors.onStage),
          label: SizedBox(width: double.infinity, child: Text(label, textAlign: TextAlign.center)),
          labelStyle: TextStyle(color: selected ? NafarBrand.navy : NafarColors.onStage, fontWeight: FontWeight.w700),
          selectedColor: NafarBrand.gold,
          backgroundColor: NafarColors.stage,
          onSelected: (_) => ctl.select(look.copyWith(gender: g)),
        ),
      );
    }

    Widget tone(SkinTone t, String label) {
      final selected = look.tone == t;
      return Expanded(
        child: InkWell(
          key: Key('look-tone-${t.name}'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => ctl.select(look.copyWith(tone: t)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: NafarSpacing.sm),
            child: Column(children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _toneColors[t],
                  shape: BoxShape.circle,
                  border: Border.all(color: selected ? NafarBrand.gold : Colors.transparent, width: 3),
                ),
                child: selected ? const Icon(Icons.check, color: Colors.white) : null,
              ),
              const SizedBox(height: NafarSpacing.xs),
              Text(label,
                  style: TextStyle(
                      color: selected ? NafarBrand.goldLight : NafarColors.onStageMuted, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(l10n.lookTitle,
              style: const TextStyle(color: NafarColors.onStage, fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: NafarSpacing.xs),
          Text(l10n.lookHint, style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 13)),
          const SizedBox(height: NafarSpacing.md),
          Row(children: <Widget>[
            gender(FigureGender.man, l10n.lookMan, Icons.face_outlined),
            const SizedBox(width: NafarSpacing.sm),
            gender(FigureGender.woman, l10n.lookWoman, Icons.face_3_outlined),
          ]),
          const SizedBox(height: NafarSpacing.md),
          Text(l10n.lookTone, style: const TextStyle(color: NafarColors.onStage, fontWeight: FontWeight.w700)),
          Row(children: <Widget>[
            tone(SkinTone.light, l10n.toneLight),
            tone(SkinTone.medium, l10n.toneMedium),
            tone(SkinTone.dark, l10n.toneDark),
          ]),
        ]),
      ),
    );
  }
}
