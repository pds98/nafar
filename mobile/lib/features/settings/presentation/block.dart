import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../auth/data/auth_repository.dart';

/// Asks once more, then blocks someone. True once done: the caller reloads what it shows.
Future<bool> confirmBlock(BuildContext context, WidgetRef ref, String userId, String name) async {
  final l10n = context.l10n;
  final repo = ref.read(authRepositoryProvider);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.blockTitle(name)),
      content: Text(l10n.blockBody),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
        FilledButton(
          key: const Key('block-confirm'),
          style: FilledButton.styleFrom(backgroundColor: NafarColors.danger, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.blockAction),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await repo.block(userId, on: true);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.blockDone(name))));
    }
    return true;
  } on Object catch (e) {
    if (context.mounted) showErrorSnack(context, e);
    return false;
  }
}
