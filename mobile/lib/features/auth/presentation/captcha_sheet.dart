import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../../core/l10n/l10n.dart';

/// Shows the bot check and returns a one-time token, or null when the user
/// closed it. Overridden in tests (no web view there).
typedef CaptchaSolver = Future<String?> Function(
    BuildContext context, String language);

final captchaSolverProvider =
    Provider<CaptchaSolver>((ref) => showCaptchaSheet);

/// Only our captcha page and the bot-check provider (over https) may load in
/// the web view.
bool captchaNavigationAllowed(Uri page, String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.host == page.host &&
      uri.scheme == page.scheme &&
      uri.port == page.port) {
    return true;
  }
  return uri.scheme == 'https' && uri.host == 'challenges.cloudflare.com';
}

Future<String?> showCaptchaSheet(BuildContext context, String language) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _CaptchaSheet(language: language),
  );
}

class _CaptchaSheet extends StatefulWidget {
  const _CaptchaSheet({required this.language});

  final String language;

  @override
  State<_CaptchaSheet> createState() => _CaptchaSheetState();
}

class _CaptchaSheetState extends State<_CaptchaSheet> {
  late final WebViewController _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final page = Uri.parse('${AppConfig.apiBaseUrl}/captcha')
        .replace(queryParameters: {'lang': widget.language});
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('NafarCaptcha', onMessageReceived: (m) {
        if (!mounted) return;
        if (m.message.startsWith('ok:')) {
          Navigator.of(context).pop(m.message.substring(3));
        } else {
          setState(() => _failed = true);
        }
      })
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (req) => captchaNavigationAllowed(page, req.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      ))
      ..loadRequest(page);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.captchaTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(l10n.captchaHint, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            SizedBox(
                height: 120, child: WebViewWidget(controller: _controller)),
            if (_failed) ...[
              const SizedBox(height: 8),
              Text(l10n.errorCaptcha,
                  style: TextStyle(color: theme.colorScheme.error)),
              TextButton(
                onPressed: () {
                  setState(() => _failed = false);
                  unawaited(_controller.reload());
                },
                child: Text(l10n.retry),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
