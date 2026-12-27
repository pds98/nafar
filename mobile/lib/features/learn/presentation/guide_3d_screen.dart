import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/open_page.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../data/guide_3d.dart';
import '../data/learn_content.dart';
import 'guide_3d_overlay.dart';
import 'guide_look_sheet.dart';
import 'learn_widgets.dart';

export '../data/guide_3d.dart';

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
    final steps = topic == null ? const <(LearnStep, List<Guide3dFrame>)>[] : guide3dSteps(topic);
    final count = steps.length;
    return Scaffold(
      backgroundColor: NafarColors.stage,
      appBar: AppBar(
        backgroundColor: NafarColors.stage,
        foregroundColor: NafarColors.onStage,
        title: Text(topic?.title ?? '', style: const TextStyle(color: NafarColors.onStage)),
        actions: <Widget>[
          const GuideLookButton(),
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
                      final (step, frames) = steps[i];
                      return _StepPage(step: step, frames: frames, number: i + 1, total: count);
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
                        style:
                            FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
                        onPressed:
                            _index == count - 1 ? () => Navigator.of(context).maybePop() : () => _go(_index + 1, count),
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

class _StepPage extends StatefulWidget {
  const _StepPage({required this.step, required this.frames, required this.number, required this.total});

  final LearnStep step;
  final List<Guide3dFrame> frames;
  final int number;
  final int total;

  @override
  State<_StepPage> createState() => _StepPageState();
}

class _StepPageState extends State<_StepPage> {
  int _frame = 0;
  Timer? _cycle;

  @override
  void initState() {
    super.initState();
    // Steps done on one side then the other (arms, feet, nose) show each side in turn.
    if (widget.frames.length > 1) {
      _cycle = Timer.periodic(const Duration(milliseconds: 3200), (_) {
        if (mounted) setState(() => _frame = (_frame + 1) % widget.frames.length);
      });
    }
  }

  @override
  void dispose() {
    _cycle?.cancel();
    super.dispose();
  }

  void _pick(int i) {
    _cycle?.cancel();
    setState(() => _frame = i);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final step = widget.step;
    final frames = widget.frames;
    final frame = frames[_frame];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Expanded(
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(NafarRadius.hero),
              child: AspectRatio(
                aspectRatio: 3 / 4,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 350),
                  child: Guide3dFrameView(
                    key: Key('guide3d-image-${widget.number}-$_frame'),
                    frame: frame,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (frames.length > 1) ...<Widget>[
          const SizedBox(height: NafarSpacing.sm),
          Row(children: <Widget>[
            for (var i = 0; i < frames.length; i++) ...<Widget>[
              if (i > 0)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.arrow_forward, size: 14, color: NafarColors.onStageMuted),
                ),
              Flexible(
                child: _SideChip(
                  key: Key('guide3d-side-${widget.number}-$i'),
                  label: sideLabel(l10n, frames[i].side) ?? '${i + 1}',
                  order: i + 1,
                  selected: i == _frame,
                  onTap: () => _pick(i),
                ),
              ),
            ],
          ]),
        ],
        const SizedBox(height: NafarSpacing.md),
        Text(l10n.learn3dStep(widget.number, widget.total),
            style: const TextStyle(color: NafarBrand.goldLight, fontWeight: FontWeight.w700, fontSize: 13)),
        const SizedBox(height: NafarSpacing.xs),
        Text(step.title, style: const TextStyle(color: NafarColors.onStage, fontWeight: FontWeight.w800, fontSize: 20)),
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
        if (step.action == LearnAction.duas)
          TextButton.icon(
            key: const Key('guide3d-duas'),
            style: TextButton.styleFrom(
                foregroundColor: NafarBrand.goldLight, padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
            icon: Icon(learnIcon(LearnIds.duas), size: 18),
            label: Text(l10n.learnSeeDuas),
            onPressed: () => context.openPage(Routes.learnTopic(LearnIds.duas)),
          ),
      ]),
    );
  }
}

class _SideChip extends StatelessWidget {
  const _SideChip({super.key, required this.label, required this.order, required this.selected, required this.onTap});

  final String label;
  final int order;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? NafarBrand.gold.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? NafarBrand.gold : const Color(0x33FFFFFF)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          CircleAvatar(
            radius: 9,
            backgroundColor: selected ? NafarBrand.gold : const Color(0x33FFFFFF),
            child: Text('$order',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: selected ? NafarBrand.navy : NafarColors.onStage)),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: selected ? NafarBrand.goldLight : NafarColors.onStageMuted,
                    fontWeight: FontWeight.w700,
                    fontSize: 13)),
          ),
        ]),
      ),
    );
  }
}
