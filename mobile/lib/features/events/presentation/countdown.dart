import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';

/// Live countdown to [target], refreshed every second.
class Countdown extends StatefulWidget {
  const Countdown({super.key, required this.target, this.now});

  final DateTime target;

  /// Injectable clock (tests).
  final DateTime Function()? now;

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _timer;

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (!widget.target.isAfter(_now())) _timer?.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final remaining = widget.target.difference(_now());
    if (remaining.isNegative || remaining == Duration.zero) {
      return Text(
        l10n.eventStarted,
        style: const TextStyle(color: NafarColors.textMuted),
      );
    }
    final p = splitDuration(remaining);
    final units = <(int, String)>[
      (p.days, l10n.countdownDays),
      (p.hours, l10n.countdownHours),
      (p.minutes, l10n.countdownMinutes),
      (p.seconds, l10n.countdownSeconds),
    ];
    return Semantics(
      liveRegion: false,
      label:
          '${l10n.countdownTitle} ${units.map((u) => '${u.$1} ${u.$2}').join(' ')}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              l10n.countdownTitle,
              style: const TextStyle(color: NafarColors.textMuted),
            ),
            const SizedBox(height: NafarSpacing.xs),
            Row(
              children: <Widget>[
                for (final u in units) ...<Widget>[
                  _Cell(value: u.$1, unit: u.$2),
                  const SizedBox(width: NafarSpacing.sm),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.value, required this.unit});

  final int value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 56),
      padding: const EdgeInsets.symmetric(
        horizontal: NafarSpacing.sm,
        vertical: NafarSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: NafarColors.surfaceAlt,
        borderRadius: BorderRadius.circular(NafarRadius.sm),
        border: Border.all(color: NafarColors.border),
      ),
      child: Column(
        children: <Widget>[
          Text(
            value.toString().padLeft(2, '0'),
            style: const TextStyle(
              fontSize: NafarTypography.sizeXl,
              fontWeight: FontWeight.w700,
              color: NafarColors.primaryStrong,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          Text(
            unit,
            style: const TextStyle(
              color: NafarColors.textMuted,
              fontSize: NafarTypography.sizeXs,
            ),
          ),
        ],
      ),
    );
  }
}
