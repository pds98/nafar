import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final locale = ref.watch(localeControllerProvider);
    final me = ref.watch(meProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: NafarSpacing.md),
        children: <Widget>[
          if (me != null)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(me.fullName),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              NafarSpacing.lg,
              NafarSpacing.lg,
              NafarSpacing.lg,
              NafarSpacing.sm,
            ),
            child: Text(
              l10n.languageLabel,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          for (final l in nafarLocales)
            ListTile(
              leading: Icon(
                l.languageCode == locale.languageCode
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: NafarColors.primary,
              ),
              title: Text(nafarLocaleNames[l.languageCode] ?? l.languageCode),
              onTap: () =>
                  ref.read(localeControllerProvider.notifier).setLocale(l),
            ),
          const Divider(),
          ListTile(
            key: const Key('settings-preferences'),
            leading: const Icon(Icons.tune),
            title: Text(l10n.settingsPreferences),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.interests),
          ),
          ListTile(
            key: const Key('settings-notifications'),
            leading: const Icon(Icons.notifications_none),
            title: Text(l10n.notifSettingsTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.notificationSettings),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout),
            title: Text(l10n.logout),
            onTap: () => ref.read(authControllerProvider.notifier).logout(),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(NafarSpacing.lg),
            child: Text(
              l10n.aboutNafar,
              style: const TextStyle(color: NafarColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
