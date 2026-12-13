import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/app.dart';
import 'package:nafar/core/l10n/locale_controller.dart';

import 'helpers.dart';

void main() {
  test('text direction follows the locale', () {
    expect(textDirectionFor(const Locale('ar')), TextDirection.rtl);
    expect(textDirectionFor(const Locale('fr')), TextDirection.ltr);
    expect(textDirectionFor(const Locale('wo')), TextDirection.ltr);
    expect(intlLocaleFor(const Locale('wo')), 'fr');
  });

  testWidgets('NafarDirectionality applies RTL for Arabic', (tester) async {
    late TextDirection seen;
    await tester.pumpWidget(
      testApp(
        NafarDirectionality(
          locale: const Locale('ar'),
          child: Builder(
            builder: (context) {
              seen = Directionality.of(context);
              return const SizedBox();
            },
          ),
        ),
        locale: const Locale('ar'),
      ),
    );
    await tester.pumpAndSettle();
    expect(seen, TextDirection.rtl);
  });

  testWidgets('Wolof locale loads with French framework fallback', (
    tester,
  ) async {
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) =>
              Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
        locale: const Locale('wo'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('OK'), findsOneWidget);
  });
}
