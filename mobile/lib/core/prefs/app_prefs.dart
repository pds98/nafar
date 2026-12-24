import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the person chose on first launch: kept on the phone only.
class AppPrefs {
  const AppPrefs({
    this.welcomeSeen = true,
    this.interestsDone = true,
    this.riwaya,
    this.interests = const <String>{},
  });

  /// Shown the welcome pages once, before the first sign-in.
  final bool welcomeSeen;

  /// Picked a reading and interests once, after the first sign-in.
  final bool interestsDone;

  /// Preferred reading for the feed: 'hafs', 'warsh' or null (both).
  final String? riwaya;

  /// Interest ids, see [Interest].
  final Set<String> interests;

  AppPrefs copyWith({bool? welcomeSeen, bool? interestsDone, String? riwaya, bool clearRiwaya = false,
          Set<String>? interests}) =>
      AppPrefs(
        welcomeSeen: welcomeSeen ?? this.welcomeSeen,
        interestsDone: interestsDone ?? this.interestsDone,
        riwaya: clearRiwaya ? null : (riwaya ?? this.riwaya),
        interests: interests ?? this.interests,
      );
}

/// The interests offered on the "what touches you" page.
abstract final class Interest {
  static const recitations = 'recitations';
  static const young = 'young';
  static const live = 'live';
  static const learn = 'learn';
  static const daaras = 'daaras';
  static const nights = 'nights';
  static const all = <String>[recitations, young, live, learn, daaras, nights];
}

/// Where preferences live. Tests and the default use [MemoryPrefsStore].
abstract class PrefsStore {
  AppPrefs read();
  Future<void> write(AppPrefs prefs);
}

class MemoryPrefsStore implements PrefsStore {
  MemoryPrefsStore([this._prefs = const AppPrefs()]);

  AppPrefs _prefs;

  @override
  AppPrefs read() => _prefs;

  @override
  Future<void> write(AppPrefs prefs) async => _prefs = prefs;
}

class SharedPrefsStore implements PrefsStore {
  SharedPrefsStore(this._sp, {String? account})
      : _suffix = account == null ? '' : '.v2.$account';

  final String _suffix;

  static Future<SharedPrefsStore> open() async => SharedPrefsStore(await SharedPreferences.getInstance());

  final SharedPreferences _sp;
  static const _welcome = 'nafar.welcome_seen';
  String get _interestsDone => 'nafar.interests_done$_suffix';
  String get _riwaya => 'nafar.riwaya$_suffix';
  String get _interests => 'nafar.interests$_suffix';

  @override
  AppPrefs read() => AppPrefs(
        welcomeSeen: _sp.getBool(_welcome) ?? false,
        interestsDone: _sp.getBool(_interestsDone) ?? false,
        riwaya: _sp.getString(_riwaya),
        interests: (_sp.getStringList(_interests) ?? const <String>[]).toSet(),
      );

  @override
  Future<void> write(AppPrefs p) async {
    await _sp.setBool(_welcome, p.welcomeSeen);
    await _sp.setBool(_interestsDone, p.interestsDone);
    if (p.riwaya == null) {
      await _sp.remove(_riwaya);
    } else {
      await _sp.setString(_riwaya, p.riwaya!);
    }
    await _sp.setStringList(_interests, p.interests.toList());
  }
}

/// Overridden in main() with the phone's storage; in-memory (all done) otherwise.
final prefsStoreProvider = Provider<PrefsStore>((ref) => MemoryPrefsStore());

class AppPrefsController extends StateNotifier<AppPrefs> {
  AppPrefsController(this._store) : super(_store.read());

  final PrefsStore _store;

  Future<void> _set(AppPrefs p) async {
    state = p;
    await _store.write(p);
  }

  Future<void> welcomeDone() => _set(state.copyWith(welcomeSeen: true));

  Future<void> saveInterests({required String? riwaya, required Set<String> interests}) => _set(state.copyWith(
      interestsDone: true, welcomeSeen: true, riwaya: riwaya, clearRiwaya: riwaya == null, interests: interests));
}

final appPrefsProvider =
    StateNotifierProvider<AppPrefsController, AppPrefs>((ref) => AppPrefsController(ref.watch(prefsStoreProvider)));
