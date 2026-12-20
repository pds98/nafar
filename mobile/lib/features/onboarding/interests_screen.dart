import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/l10n.dart';
import '../../core/prefs/app_prefs.dart';
import '../../core/router/routes.dart';
import '../../core/theme/tokens.dart';
import 'night_sky.dart';

/// "What touches you?": the preferred reading (starts the feed's filter) and interests.
/// Shown once after the first sign-in, then from Settings.
class InterestsScreen extends ConsumerStatefulWidget {
  const InterestsScreen({super.key});

  @override
  ConsumerState<InterestsScreen> createState() => _InterestsScreenState();
}

class _InterestsScreenState extends ConsumerState<InterestsScreen> {
  late String _riwaya = ref.read(appPrefsProvider).riwaya ?? 'all';
  late final Set<String> _likes = <String>{...ref.read(appPrefsProvider).interests};

  String _label(AppLocalizations l10n, String id) => switch (id) {
        Interest.recitations => l10n.interestRecitations,
        Interest.young => l10n.interestYoung,
        Interest.live => l10n.interestLive,
        Interest.learn => l10n.interestLearn,
        Interest.daaras => l10n.interestDaaras,
        _ => l10n.interestNights,
      };

  IconData _icon(String id) => switch (id) {
        Interest.recitations => Icons.graphic_eq,
        Interest.young => Icons.auto_awesome,
        Interest.live => Icons.sensors,
        Interest.learn => Icons.menu_book_outlined,
        Interest.daaras => Icons.volunteer_activism_outlined,
        _ => Icons.stadium_outlined,
      };

  Future<void> _save() async {
    await ref.read(appPrefsProvider.notifier).saveInterests(
          riwaya: _riwaya == 'all' ? null : _riwaya,
          interests: _likes,
        );
    if (!mounted) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.interestsSaved)));
    } else {
      context.go(Routes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const label = TextStyle(color: NafarBrand.goldLight, fontWeight: FontWeight.w800, letterSpacing: 0.4);
    return Scaffold(
      backgroundColor: NafarBrand.emerald,
      appBar: Navigator.of(context).canPop()
          ? AppBar(backgroundColor: Colors.transparent, foregroundColor: NafarBrand.ivory, elevation: 0)
          : null,
      body: Stack(fit: StackFit.expand, children: <Widget>[
        const IgnorePointer(child: NightSky(stars: 28, opacity: 0.5, seed: 3)),
        SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.xxl, NafarSpacing.gutter, NafarSpacing.xl),
            children: <Widget>[
              Text(l10n.interestsTitle,
                  style: const TextStyle(
                      fontFamily: NafarTypography.displayFamily,
                      fontSize: 36,
                      height: 1.05,
                      fontWeight: FontWeight.w700,
                      color: NafarBrand.ivory)),
              const SizedBox(height: NafarSpacing.md),
              Text(l10n.interestsSubtitle, style: const TextStyle(color: Color(0xD9FAF8F1), height: 1.5)),
              const SizedBox(height: NafarSpacing.xxl),
              Text(l10n.interestsRiwaya.toUpperCase(), style: label),
              const SizedBox(height: NafarSpacing.md),
              SegmentedButton<String>(
                key: const Key('interests-riwaya'),
                style: SegmentedButton.styleFrom(
                  foregroundColor: NafarBrand.ivory,
                  selectedForegroundColor: NafarBrand.navy,
                  selectedBackgroundColor: NafarBrand.gold,
                  side: const BorderSide(color: Color(0x66E2C68B)),
                ),
                segments: <ButtonSegment<String>>[
                  const ButtonSegment<String>(value: 'hafs', label: Text('Hafs')),
                  const ButtonSegment<String>(value: 'warsh', label: Text('Warsh')),
                  ButtonSegment<String>(value: 'all', label: Text(l10n.interestsRiwayaBoth)),
                ],
                selected: <String>{_riwaya},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _riwaya = v.first),
              ),
              const SizedBox(height: NafarSpacing.xxl),
              Text(l10n.interestsLike.toUpperCase(), style: label),
              const SizedBox(height: NafarSpacing.md),
              Wrap(spacing: NafarSpacing.sm, runSpacing: NafarSpacing.sm, children: <Widget>[
                for (final id in Interest.all)
                  _Choice(
                    key: Key('interest-$id'),
                    icon: _icon(id),
                    label: _label(l10n, id),
                    selected: _likes.contains(id),
                    onTap: () => setState(() => _likes.contains(id) ? _likes.remove(id) : _likes.add(id)),
                  ),
              ]),
              const SizedBox(height: NafarSpacing.xxxl),
              FilledButton(
                key: const Key('interests-save'),
                style: FilledButton.styleFrom(
                  backgroundColor: NafarBrand.gold,
                  foregroundColor: NafarBrand.navy,
                  minimumSize: const Size.fromHeight(54),
                ),
                onPressed: _save,
                child: Text(l10n.interestsContinue),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? NafarBrand.navy : NafarBrand.ivory;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(40),
          onTap: onTap,
          child: AnimatedContainer(
            duration: NafarMotion.of(context, const Duration(milliseconds: 220)),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              color: selected ? NafarBrand.gold : const Color(0x1AFAF8F1),
              borderRadius: BorderRadius.circular(40),
              border: Border.all(color: selected ? NafarBrand.gold : const Color(0x40E2C68B)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Icon(icon, size: 18, color: selected ? NafarBrand.navy : NafarBrand.goldLight),
              const SizedBox(width: 8),
              Text(label, style: TextStyle(fontFamily: NafarTypography.fontFamily, fontWeight: FontWeight.w700, color: fg)),
            ]),
          ),
        ),
      ),
    );
  }
}
