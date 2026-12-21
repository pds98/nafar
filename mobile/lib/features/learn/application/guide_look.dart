import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum FigureGender { man, woman }

enum SkinTone { light, medium, dark }

/// Who the 3D figure of the guides and of the Qibla looks like: chosen by the person, kept on the phone only.
class GuideLook {
  const GuideLook({this.gender = FigureGender.man, this.tone = SkinTone.medium});

  final FigureGender gender;
  final SkinTone tone;

  /// Folder of the pictures for this look, under assets/images/learn/3d/ and assets/images/learn/qibla/.
  String get dir {
    final g = gender == FigureGender.woman ? 'woman/' : '';
    final t = switch (tone) {
      SkinTone.light => 'light/',
      SkinTone.medium => '',
      SkinTone.dark => 'dark/',
    };
    return '$g$t';
  }

  GuideLook copyWith({FigureGender? gender, SkinTone? tone}) =>
      GuideLook(gender: gender ?? this.gender, tone: tone ?? this.tone);

  String get id => '${gender.name}.${tone.name}';

  static GuideLook parse(String? id) {
    final parts = (id ?? '').split('.');
    FigureGender g = FigureGender.man;
    SkinTone t = SkinTone.medium;
    for (final v in FigureGender.values) {
      if (parts.isNotEmpty && parts[0] == v.name) g = v;
    }
    for (final v in SkinTone.values) {
      if (parts.length > 1 && parts[1] == v.name) t = v;
    }
    return GuideLook(gender: g, tone: t);
  }

  @override
  bool operator ==(Object other) => other is GuideLook && other.gender == gender && other.tone == tone;

  @override
  int get hashCode => Object.hash(gender, tone);
}

class GuideLookController extends StateNotifier<GuideLook> {
  GuideLookController() : super(const GuideLook()) {
    _load();
  }

  static const _key = 'nafar.guide_look';

  Future<void> _load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final id = sp.getString(_key);
      if (id != null && mounted) state = GuideLook.parse(id);
    } catch (_) {
      // No storage: keep the default.
    }
  }

  Future<void> select(GuideLook look) async {
    state = look;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, look.id);
    } catch (_) {}
  }
}

final guideLookProvider = StateNotifierProvider<GuideLookController, GuideLook>((_) => GuideLookController());
