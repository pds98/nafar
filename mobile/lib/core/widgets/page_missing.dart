import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../l10n/l10n.dart';
import '../router/routes.dart';
import '../theme/tokens.dart';

/// A link that leads nowhere: say it in the person's language, and offer the way home.
class PageMissingScreen extends StatelessWidget {
  const PageMissingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(NafarSpacing.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Text(l10n.pageMissingTitle, style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: NafarSpacing.sm),
            Text(l10n.pageMissingBody,
                textAlign: TextAlign.center, style: const TextStyle(color: NafarColors.textMuted, height: 1.45)),
            const SizedBox(height: NafarSpacing.xl),
            FilledButton(
              key: const Key('page-missing-home'),
              onPressed: () => context.go(Routes.home),
              child: Text(l10n.pageMissingHome),
            ),
          ]),
        ),
      ),
    );
  }
}
