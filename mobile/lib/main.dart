import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'app.dart';
import 'core/offline/offline_files.dart';
import 'core/prefs/app_prefs.dart';
import 'features/quran_progress/data/progress_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Load CLDR date symbols for fr / en / ar (Wolof falls back to fr).
  await initializeDateFormatting();
  final prefs = await SharedPrefsStore.open();
  final progress = await SharedPrefsProgressStore.open();
  // Saved recitations, texts and videos; in memory if the phone's storage cannot be opened.
  OfflineFiles offline = deviceOfflineFiles();
  try {
    await offline.init();
  } on Object {
    offline = MemoryOfflineFiles();
  }
  runApp(ProviderScope(
    overrides: <Override>[
      prefsStoreProvider.overrideWithValue(prefs),
      progressStoreProvider.overrideWithValue(progress),
      offlineFilesProvider.overrideWithValue(offline),
    ],
    child: const NafarApp(),
  ));
}
