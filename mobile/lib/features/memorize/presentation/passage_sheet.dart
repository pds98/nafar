import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/theme/tokens.dart';
import 'lesson_screen.dart' show lessonMaxVerses;

/// Which verses to learn.
Future<({int first, int last})?> showPassageSheet(BuildContext context, Surah surah, int first, int last) =>
    showModalBottomSheet<({int first, int last})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _PassageSheet(surah: surah, first: first, last: last),
    );

class _PassageSheet extends StatefulWidget {
  const _PassageSheet({required this.surah, required this.first, required this.last});

  final Surah surah;
  final int first;
  final int last;

  @override
  State<_PassageSheet> createState() => _PassageSheetState();
}

class _PassageSheetState extends State<_PassageSheet> {
  late int _first = widget.first;
  late int _last = widget.last;

  Widget _pick(String key, String label, int value, int from, int to, ValueChanged<int> onChanged) => Expanded(
        child: DropdownButtonFormField<int>(
          key: Key('$key-$from-$to-$value'),
          initialValue: value,
          isExpanded: true,
          menuMaxHeight: 320,
          decoration: InputDecoration(labelText: label),
          items: <DropdownMenuItem<int>>[
            for (var v = from; v <= to; v++) DropdownMenuItem<int>(value: v, child: Text('$v')),
          ],
          onChanged: (v) => setState(() => onChanged(v!)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final n = widget.surah.ayahs;
    final most = math.min(n, _first + lessonMaxVerses - 1);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.lg),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(l10n.lessonPassageChange, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: NafarSpacing.lg),
          Row(children: <Widget>[
            _pick('lesson-first', l10n.lessonFrom, _first, 1, n, (v) {
              _first = v;
              _last = _last.clamp(v, math.min(n, v + lessonMaxVerses - 1));
            }),
            const SizedBox(width: NafarSpacing.md),
            _pick('lesson-last', l10n.lessonTo, _last, _first, most, (v) => _last = v),
          ]),
          if (n > lessonMaxVerses)
            Padding(
              padding: const EdgeInsets.only(top: NafarSpacing.sm),
              child: Text(l10n.lessonPassageMax(lessonMaxVerses), style: Theme.of(context).textTheme.bodySmall),
            ),
          const SizedBox(height: NafarSpacing.lg),
          FilledButton(
            key: const Key('lesson-passage-ok'),
            onPressed: () => Navigator.of(context).pop((first: _first, last: _last)),
            child: Text(l10n.lessonPassageOk),
          ),
        ]),
      ),
    );
  }
}
