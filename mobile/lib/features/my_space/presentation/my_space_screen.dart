import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/phone.dart';

/// "Moi": what I publish (my page, my videos), what I take part in (auditions, daaras, events
/// in a hall with their requests and tickets) and my account. Coran and Communauté are tabs.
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
          _Section(l10n.mySpaceSectionMine),
          if (me != null)
            ListTile(
              key: const Key('my-space-page'),
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(l10n.mySpacePage),
              subtitle: Text(l10n.mySpacePageHint),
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
          _Section(l10n.mySpaceSectionTakePart),
          ListTile(
            key: const Key('my-space-talents'),
            leading: const Icon(Icons.mic_none_outlined),
            title: Text(l10n.talentsTitle),
            subtitle: Text(l10n.mySpaceTalentsHint),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.watchTalents),
          ),
          ListTile(
            key: const Key('my-space-impact'),
            leading: const Icon(Icons.volunteer_activism_outlined),
            title: Text(l10n.impactTitle),
            subtitle: Text(l10n.impactMySpaceSubtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.impact),
          ),
          ListTile(
            key: const Key('my-space-events'),
            leading: const Icon(Icons.stadium_outlined),
            title: Text(l10n.mySpaceEvents),
            subtitle: Text(l10n.mySpaceEventsHint),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.go(Routes.events),
          ),
          _Section(l10n.mySpaceSectionAccount),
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

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.lg, NafarSpacing.gutter, NafarSpacing.xs),
        child: Text(title.toUpperCase(),
            style: const TextStyle(
                color: NafarColors.textMuted, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
      );
}
