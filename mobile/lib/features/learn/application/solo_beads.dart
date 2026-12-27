import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The dhikr someone counts alone: what, how many, and how far.
class SoloBeads {
  const SoloBeads(this.label, this.total, this.count);

  final String label;
  final int total;
  final int count;
}

/// Keeps the count on this phone only, per account, so that closing the app loses nothing.
class SoloBeadsKeeper extends StateNotifier<SoloBeads?> {
  SoloBeadsKeeper([this._disk, String account = '']) : _key = 'nafar.beads.v1.$account', super(null) {
    try {
      final raw = _disk?.getString(_key);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      state = SoloBeads(j['label'] as String, j['total'] as int, j['count'] as int);
    } on Object {
      // unreadable: start afresh
    }
  }

  final SharedPreferences? _disk;
  final String _key;

  void save(SoloBeads b) {
    state = b;
    _disk?.setString(_key, jsonEncode(<String, Object>{'label': b.label, 'total': b.total, 'count': b.count}));
  }
}

/// In memory by default; main() gives it the phone's storage.
final soloBeadsProvider = StateNotifierProvider<SoloBeadsKeeper, SoloBeads?>((ref) => SoloBeadsKeeper());
