import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../data/learn_content.dart';
import 'learn_widgets.dart';

/// 3D pictures (Higgsfield) for each step: section index -> one picture per step, in order.
/// Same pictures in every language.
const guide3dImages = <String, Map<int, List<String>>>{
  LearnIds.wudu: <int, List<String>>{
    0: <String>['w1', 'w2', 'w3', 'w4', 'w5', 'w6', 'w7', 'w8', 'w9'],
  },
  LearnIds.salat: <int, List<String>>{
    0: <String>['s1', 's2', 's3', 's4', 's5', 's6', 's5'],
    1: <String>['s8', 's9'],
  },
};

String guide3dAsset(String key) => 'assets/images/learn/3d/$key.webp';

bool hasGuide3d(String topicId) => guide3dImages.containsKey(topicId);

/// The steps of a guide that have a 3D picture, in order.
List<(LearnStep, String)> guide3dSteps(LearnTopic topic) {
  final images = guide3dImages[topic.id] ?? const <int, List<String>>{};
  final out = <(LearnStep, String)>[];
  for (var s = 0; s < topic.sections.length; s++) {
    final keys = images[s];
    if (keys == null) continue;
    final steps = topic.sections[s].steps;
    for (var i = 0; i < steps.length && i < keys.length; i++) {
      out.add((steps[i], keys[i]));
    }
  }
  return out;
}

/// Full-screen 3D guide: one step per page, the gesture highlighted in light, its words below.
class Guide3dScreen extends StatefulWidget {
  const Guide3dScreen({super.key, required this.topicId});

  final String topicId;

  @override
  State<Guide3dScreen> createState() => _Guide3dScreenState();
}

class _Guide3dScreenState extends State<Guide3dScreen> {
  final _pages = PageController();
  int _index = 0;
  Timer? _auto;

  @override
  void dispose() {
    _auto?.cancel();
    _pages.dispose();
    super.dispose();
  }

  void _go(int i, int count) {
    if (i < 0 || i >= count) return;
    _pages.animateToPage(i, duration: const Duration(milliseconds: 320), curve: Curves.easeOut);
  }

  void _toggleAuto(int count) {
    if (_auto != null) {
      _auto!.cancel();
      setState(() => _auto = null);
      return;
    }
    setState(() {
      _auto = Timer.periodic(const Duration(seconds: 6), (t) {
        if (_index >= count - 1) {
          t.cancel();
          if (mounted) setState(() => _auto = null);
          return;
        }
        _go(_index + 1, count);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final topic = learnTopic(learnLang(context), widget.topicId);
    final steps = topic == null ? const <(LearnStep, String)>[] : guide3dSteps(topic);
    final count = steps.length;
    return Scaffold(
      backgroundColor: NafarColors.stage,
      appBar: AppBar(
        backgroundColor: NafarColors.stage,
        foregroundColor: NafarColors.onStage,
        title: Text(topic?.title ?? '', style: const TextStyle(color: NafarColors.onStage)),
        actions: <Widget>[
          if (count > 1)
            IconButton(
              key: const Key('guide3d-auto'),
              tooltip: _auto == null ? l10n.learn3dPlay : l10n.learn3dPause,
              icon: Icon(_auto == null ? Icons.play_circle_outline : Icons.pause_circle_outline),
              onPressed: () => _toggleAuto(count),
            ),
        ],
      ),
      body: count == 0
          ? const SizedBox.shrink()
          : SafeArea(
              child: Column(children: <Widget>[
                Expanded(
                  child: PageView.builder(
                    key: const Key('guide3d-pages'),
                    controller: _pages,
                    itemCount: count,
                    onPageChanged: (i) => setState(() => _index = i),
                    itemBuilder: (context, i) {
                      final (step, image) = steps[i];
                      return _StepPage(step: step, image: image, number: i + 1, total: count);
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: NafarSpacing.sm),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
                    for (var i = 0; i < count; i++)
                      Container(
                        width: i == _index ? 18 : 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: i == _index ? NafarBrand.gold : NafarColors.onStageMuted.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.md),
                  child: Row(children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('guide3d-prev'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: NafarColors.onStage,
                          side: const BorderSide(color: Color(0x33FFFFFF)),
                        ),
                        onPressed: _index == 0 ? null : () => _go(_index - 1, count),
                        icon: const Icon(Icons.chevron_left),
                        label: Text(l10n.learn3dPrev),
                      ),
                    ),
                    const SizedBox(width: NafarSpacing.md),
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('guide3d-next'),
                        style: FilledButton.styleFrom(
                            backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
                        onPressed: _index == count - 1 ? () => Navigator.of(context).maybePop() : () => _go(_index + 1, count),
                        icon: Icon(_index == count - 1 ? Icons.check : Icons.chevron_right),
                        label: Text(_index == count - 1 ? l10n.learn3dDone : l10n.learn3dNext),
                      ),
                    ),
                  ]),
                ),
              ]),
            ),
    );
  }
}

class _StepPage extends StatelessWidget {
  const _StepPage({required this.step, required this.image, required this.number, required this.total});

  final LearnStep step;
  final String image;
  final int number;
  final int total;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Expanded(
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(NafarRadius.hero),
              child: AspectRatio(
                aspectRatio: 3 / 4,
                child: Image.asset(guide3dAsset(image),
                    key: Key('guide3d-image-$number'),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const ColoredBox(color: NafarColors.stageSurface)),
              ),
            ),
          ),
        ),
        const SizedBox(height: NafarSpacing.md),
        Text(l10n.learn3dStep(number, total),
            style: const TextStyle(color: NafarBrand.goldLight, fontWeight: FontWeight.w700, fontSize: 13)),
        const SizedBox(height: NafarSpacing.xs),
        Text(step.title,
            style: const TextStyle(color: NafarColors.onStage, fontWeight: FontWeight.w800, fontSize: 20)),
        if (step.text.isNotEmpty) ...<Widget>[
          const SizedBox(height: NafarSpacing.xs),
          Text(step.text,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: NafarColors.onStageMuted, height: 1.4)),
        ],
        if (step.arabic != null) ...<Widget>[
          const SizedBox(height: NafarSpacing.xs),
          Align(
            alignment: Alignment.centerRight,
            child: Text(step.arabic!,
                textDirection: TextDirection.rtl,
                style: const TextStyle(color: NafarBrand.goldLight, fontSize: 18, height: 1.5)),
          ),
        ],
      ]),
    );
  }
}
