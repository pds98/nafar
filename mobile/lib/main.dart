import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'app.dart';
import 'core/prefs/app_prefs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load CLDR date symbols for fr / en / ar (Wolof falls back to fr).
  await initializeDateFormatting();
  final prefs = await SharedPrefsStore.open();
  runApp(ProviderScope(
    overrides: <Override>[prefsStoreProvider.overrideWithValue(prefs)],
    child: const NafarApp(),
  ));
}
