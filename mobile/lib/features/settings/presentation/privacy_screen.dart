import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/data/auth_repository.dart';
import '../../watch/presentation/watch_widgets.dart' show HomeButton;

/// What is kept, who sees it, the rules. Open without an account: app stores ask for its address.
class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final contact = ref.watch(publicConfigProvider).valueOrNull?.contactEmail ?? '';
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.of(context).canPop() ? null : const HomeButton(),
        title: Text(l10n.privacyTitle),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(NafarSpacing.gutter),
            children: <Widget>[
              Text(l10n.privacyIntro, style: const TextStyle(height: 1.5)),
              for (final (title, body) in <(String, String)>[
                (l10n.privacyKeepT, l10n.privacyKeep),
                (l10n.privacyPhoneT, l10n.privacyPhone),
                (l10n.privacyVoiceT, l10n.privacyVoice),
                (l10n.privacyShareT, l10n.privacyShare),
                (l10n.privacyKidsT, l10n.privacyKids),
                (l10n.privacyRulesT, l10n.privacyRules),
                (l10n.privacyYouT, l10n.privacyYou),
              ]) ...<Widget>[
                const SizedBox(height: NafarSpacing.xl),
                Semantics(header: true, child: Text(title, style: text.titleMedium)),
                const SizedBox(height: NafarSpacing.xs),
                Text(body, style: const TextStyle(height: 1.5)),
              ],
              if (contact.isNotEmpty) ...<Widget>[
                const SizedBox(height: NafarSpacing.lg),
                TextButton(
                  key: const Key('privacy-contact'),
                  onPressed: () => launchUrl(Uri(scheme: 'mailto', path: contact)),
                  child: Text(l10n.privacyContact('\u2066$contact\u2069')),
                ),
              ],
              const SizedBox(height: NafarSpacing.xxl),
            ],
          ),
        ),
      ),
    );
  }
}
