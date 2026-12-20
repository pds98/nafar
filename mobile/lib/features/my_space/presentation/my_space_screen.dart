import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/phone.dart';

/// "Moi": my talent page, my videos, community, Quran, requests, tickets, settings.
class MySpaceScreen extends ConsumerWidget {
  const MySpaceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final me = ref.watch(meProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mySpaceTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: NafarSpacing.md),
        children: <Widget>[
          if (me != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: NafarSpacing.gutter,
                vertical: NafarSpacing.sm,
              ),
              child: Container(
                padding: const EdgeInsets.all(NafarSpacing.xl),
                decoration: BoxDecoration(
                  color: NafarBrand.emerald,
                  borderRadius: BorderRadius.circular(NafarRadius.hero),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      me.fullName,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(color: NafarBrand.ivory),
                    ),
                    if (me.phone != null) ...<Widget>[
                      const SizedBox(height: NafarSpacing.sm),
                      Row(
                        children: <Widget>[
                          Text(
                            formatPhoneForDisplay(me.phone!),
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(color: NafarBrand.ivory),
                          ),
                          if (me.isPhoneVerified) ...<Widget>[
                            const SizedBox(width: NafarSpacing.sm),
                            Icon(
                              Icons.verified_outlined,
                              size: 18,
                              color: NafarBrand.ivory,
                              semanticLabel: l10n.phoneVerified,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (me != null)
            ListTile(
              key: const Key('my-space-page'),
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(l10n.mySpacePage),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(Routes.watchCreator(me.id)),
            ),
          ListTile(
            key: const Key('my-space-videos'),
            leading: const Icon(Icons.video_library_outlined),
            title: Text(l10n.mySpaceVideos),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.watchPost),
          ),
          ListTile(
            key: const Key('my-space-community'),
            leading: const Icon(Icons.groups_outlined),
            title: Text(l10n.navDiscover),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.go(Routes.discover),
          ),
          ListTile(
            key: const Key('my-space-learn'),
            leading: const Icon(Icons.mosque_outlined),
            title: Text(l10n.learnTitle),
            subtitle: Text(l10n.learnSubtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.go(Routes.learn),
          ),
          ListTile(
            key: const Key('my-space-mushaf'),
            leading: const Icon(Icons.auto_stories_outlined),
            title: Text(l10n.mushafOpen),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.go(Routes.mushaf),
          ),
          ListTile(
            key: const Key('my-space-quran'),
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(l10n.navQuran),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.go(Routes.quran),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.assignment_outlined),
            title: Text(l10n.myApplicationsTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.applications),
          ),
          ListTile(
            leading: const Icon(Icons.qr_code_2_outlined),
            title: Text(l10n.ticketsTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.tickets),
          ),
          ListTile(
            key: const Key('my-space-talents'),
            leading: const Icon(Icons.mic_none_outlined),
            title: Text(l10n.talentsTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.talents),
          ),
          ListTile(
            key: const Key('my-space-impact'),
            leading: const Icon(Icons.volunteer_activism_outlined),
            title: Text(l10n.impactTitle),
            subtitle: Text(l10n.impactMySpaceSubtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.impact),
          ),
          if (me != null &&
              (me.hasRole('event_staff') || me.hasRole('platform_admin')))
            ListTile(
              leading: const Icon(Icons.door_front_door_outlined),
              title: Text(l10n.gatesTitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(Routes.gates),
            ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: Text(l10n.settingsTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.settings),
          ),
        ],
      ),
    );
  }
}
