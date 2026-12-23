import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/data/auth_repository.dart';
import '../../connect/application/connect_controller.dart';
import '../../connect/data/connect_repository.dart';
import 'watch_widgets.dart';

/// Asked once, only to write, speak or publish (never to watch): the name the others see, and one
/// button that says "I am 18 or older and I accept the rules". True once saved.
Future<bool> showQuickProfile(BuildContext context) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const QuickProfileSheet(),
    ) ??
    false;

class QuickProfileSheet extends ConsumerStatefulWidget {
  const QuickProfileSheet({super.key});

  @override
  ConsumerState<QuickProfileSheet> createState() => _QuickProfileSheetState();
}

class _QuickProfileSheetState extends ConsumerState<QuickProfileSheet> {
  final _name = TextEditingController();
  String _region = '';
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_prefill());
  }

  /// The name of the account, or the community name when only the rules changed.
  Future<void> _prefill() async {
    String name = '';
    try {
      final p = await ref.read(connectRepositoryProvider).profile();
      _region = p?.region ?? '';
      name = p?.displayName ?? (await ref.read(authRepositoryProvider).me()).fullName;
    } on Object {
      // they type it
    }
    if (mounted && _name.text.isEmpty && RegExp(r'\p{L}', unicode: true).hasMatch(name)) {
      setState(() => _name.text = name.trim());
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(connectRepositoryProvider)
          .join(displayName: _name.text.trim(), region: _region, adult: true);
      ref.invalidate(connectHomeControllerProvider);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          NafarSpacing.gutter, 0, NafarSpacing.gutter, MediaQuery.of(context).viewInsets.bottom + NafarSpacing.xl),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Text(l10n.quickProfileTitle, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: NafarSpacing.md),
        TextField(
          key: const Key('quick-profile-name'),
          controller: _name,
          maxLength: 80,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: l10n.quickProfileName, counterText: ''),
        ),
        const SizedBox(height: NafarSpacing.md),
        FilledButton(
          key: const Key('quick-profile-save'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: _busy || _name.text.trim().length < 2 ? null : _save,
          child: Text(l10n.quickProfileAccept, textAlign: TextAlign.center),
        ),
        if (error != null)
          Text(watchError(context, error), style: const TextStyle(color: NafarColors.danger)),
        const SizedBox(height: NafarSpacing.md),
        Text(l10n.connectRules, style: const TextStyle(color: NafarColors.textMuted, fontSize: 12.5, height: 1.4)),
      ]),
    );
  }
}
