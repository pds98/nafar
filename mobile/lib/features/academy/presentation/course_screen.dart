import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/status_pill.dart';
import '../application/academy_controller.dart';
import 'academy_widgets.dart';

enum _Who { existing, me, child }

/// One course: teacher, riwaya, steps (references only), then enrollment of
/// me, my child (with parental consent) or a learner already registered.
class CourseScreen extends ConsumerStatefulWidget {
  const CourseScreen({super.key, required this.courseId});

  final String courseId;

  @override
  ConsumerState<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends ConsumerState<CourseScreen> {
  _Who? _who;
  Learner? _existing;
  final _name = TextEditingController();
  DateTime? _birth;
  bool _consent = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _needsConsent =>
      _who == _Who.child ||
      (_who == _Who.existing && _existing?.isMinor == true);

  bool get _valid {
    final who = _who;
    if (who == null) return false;
    if (who == _Who.existing && _existing == null) return false;
    if (who != _Who.existing &&
        (_name.text.trim().length < 2 || _birth == null)) {
      return false;
    }
    return !_needsConsent || _consent;
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate:
          _birth ?? DateTime(now.year - (_who == _Who.child ? 10 : 30)),
      firstDate: DateTime(now.year - 100),
      lastDate: DateTime(now.year - 4),
    );
    if (d != null) setState(() => _birth = d);
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    final ok = await ref.read(academyControllerProvider.notifier).enroll(
          courseId: widget.courseId,
          learnerId: _who == _Who.existing ? _existing?.id : null,
          isSelf: _who == _Who.me,
          fullName: _name.text.trim(),
          birthDate: _birth,
          consent: _needsConsent && _consent,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.academyEnrolled)));
      await Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(academyControllerProvider);
    final course = s.course(widget.courseId);
    if (course == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.academyTitle)),
        body: Center(
          child: s.loading
              ? const CircularProgressIndicator()
              : Text(l10n.academyNoCourse),
        ),
      );
    }
    final surahs = s.surahs[course.riwaya];
    final hasSelf = s.learners.any((l) => l.isSelf);
    final enrolledHere = <String>{
      for (final e in s.enrollments)
        if (e.course.id == course.id) e.learner.id,
    };
    final existing =
        s.learners.where((l) => !enrolledHere.contains(l.id)).toList();
    final ages = switch ((course.minAge, course.maxAge)) {
      (null, null) => null,
      (final int a, null) => '$a+',
      (null, final int b) => '≤ $b',
      (final int a, final int b) => '$a–$b',
    };
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(course.title)),
      body: ListView(
        padding: const EdgeInsets.all(NafarSpacing.gutter),
        children: <Widget>[
          Wrap(
              spacing: NafarSpacing.sm,
              runSpacing: NafarSpacing.sm,
              children: <Widget>[
                StatusPill(
                    label: riwayaName(course.riwaya), tone: PillTone.info),
                StatusPill(label: levelName(context, course.level)),
                StatusPill(
                    label: academyLanguageNames[course.language] ??
                        course.language),
                if (ages != null) StatusPill(label: l10n.academyAges(ages)),
              ]),
          const SizedBox(height: NafarSpacing.md),
          Text(l10n.academyWith(course.teacherName), style: text.titleSmall),
          if (course.mode.isNotEmpty)
            Text(course.mode,
                style: const TextStyle(color: NafarColors.textMuted)),
          if (course.description.isNotEmpty) ...<Widget>[
            const SizedBox(height: NafarSpacing.md),
            Text(course.description),
          ],
          const SizedBox(height: NafarSpacing.xl),
          Text(l10n.academySteps, style: text.titleMedium),
          const SizedBox(height: NafarSpacing.sm),
          for (final (i, step) in course.steps.indexed)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                radius: 14,
                backgroundColor: NafarBrand.sage,
                child: Text('${i + 1}', style: const TextStyle(fontSize: 12)),
              ),
              title: Text(stepTitle(context, step, surahs)),
            ),
          const SizedBox(height: NafarSpacing.xl),
          if (course.seatsLeft <= 0)
            StatusPill(label: l10n.academyFull)
          else ...<Widget>[
            Text(l10n.academyWhoLearns, style: text.titleMedium),
            RadioGroup<_Who>(
              groupValue: _who,
              onChanged: (v) => setState(() {
                _who = v;
                _consent = false;
              }),
              child: Column(children: <Widget>[
                if (existing.isNotEmpty)
                  RadioListTile<_Who>(
                    key: const Key('academy-who-existing'),
                    value: _Who.existing,
                    title: Text(l10n.talentsExisting),
                  ),
                if (!hasSelf)
                  RadioListTile<_Who>(
                    key: const Key('academy-who-me'),
                    value: _Who.me,
                    title: Text(l10n.academyMe),
                  ),
                RadioListTile<_Who>(
                  key: const Key('academy-who-child'),
                  value: _Who.child,
                  title: Text(l10n.academyMyChild),
                ),
              ]),
            ),
            if (_who == _Who.existing)
              RadioGroup<String>(
                groupValue: _existing?.id,
                onChanged: (id) => setState(() {
                  _existing = existing.firstWhere((l) => l.id == id);
                  _consent = false;
                }),
                child: Column(children: <Widget>[
                  for (final l in existing)
                    RadioListTile<String>(
                      key: Key('academy-learner-${l.id}'),
                      value: l.id,
                      title: Text(l.fullName),
                    ),
                ]),
              ),
            if (_who == _Who.me || _who == _Who.child) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              TextField(
                key: const Key('academy-name'),
                controller: _name,
                decoration: InputDecoration(labelText: l10n.talentsFullName),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: NafarSpacing.md),
              OutlinedButton.icon(
                key: const Key('academy-birth'),
                onPressed: _pickBirth,
                icon: const Icon(Icons.cake_outlined),
                label: Text(_birth == null
                    ? l10n.talentsBirthDate
                    : MaterialLocalizations.of(context)
                        .formatMediumDate(_birth!)),
              ),
            ],
            if (_needsConsent) ...<Widget>[
              const SizedBox(height: NafarSpacing.lg),
              Container(
                padding: const EdgeInsets.all(NafarSpacing.lg),
                decoration: BoxDecoration(
                  color: NafarBrand.sage,
                  borderRadius: BorderRadius.circular(NafarRadius.card),
                ),
                child: Text(l10n.academyConsentText,
                    key: const Key('academy-consent-text')),
              ),
              CheckboxListTile(
                key: const Key('academy-consent'),
                value: _consent,
                onChanged: (v) => setState(() => _consent = v ?? false),
                title: Text(l10n.talentsConsentCheckbox),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
            if (s.error != null) ...<Widget>[
              const SizedBox(height: NafarSpacing.md),
              Text(academyError(context, s.error!),
                  key: const Key('academy-enroll-error'),
                  style: const TextStyle(color: NafarColors.danger)),
            ],
            const SizedBox(height: NafarSpacing.lg),
            FilledButton(
              key: const Key('academy-enroll'),
              onPressed: _valid && !_busy ? _submit : null,
              child: Text(l10n.academyEnroll),
            ),
          ],
        ],
      ),
    );
  }
}
