import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/features/auth/presentation/captcha_sheet.dart';

void main() {
  final page = Uri.parse('https://api.pilote.example.org/captcha?lang=fr');

  test('our page and the bot-check provider may load', () {
    expect(
        captchaNavigationAllowed(
            page, 'https://api.pilote.example.org/captcha?lang=wo'),
        isTrue);
    expect(
      captchaNavigationAllowed(
          page, 'https://challenges.cloudflare.com/turnstile/v0/api.js'),
      isTrue,
    );
  });

  test('anything else is refused', () {
    expect(
        captchaNavigationAllowed(page, 'https://evil.example/phish'), isFalse);
    expect(captchaNavigationAllowed(page, 'http://challenges.cloudflare.com/x'),
        isFalse);
    expect(
        captchaNavigationAllowed(page, 'http://api.pilote.example.org/captcha'),
        isFalse);
    expect(captchaNavigationAllowed(page, 'intent://whatever'), isFalse);
  });
}
