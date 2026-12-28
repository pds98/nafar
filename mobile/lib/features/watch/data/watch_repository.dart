import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/live.dart';
import '../../../core/models/watch.dart';
import '../../connect/data/connect_repository.dart' show connectConsentVersion;
import '../../talents/data/audio_picker.dart';
import '../../talents/data/tus_uploader.dart';

/// Nafar Watch: videos (`/watch`) and community recitals (`/recitals`).
class WatchRepository {
  WatchRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  static String _clip(String id) => '/watch/clips/${Uri.encodeComponent(id)}';
  static String _creator(String id) => '/watch/creators/${Uri.encodeComponent(id)}';
  static String _r(String id) => '/recitals/${Uri.encodeComponent(id)}';
  static Map<String, dynamic> get _consent =>
      <String, dynamic>{'accepted': true, 'text_version': connectConsentVersion};

  // ---------------------------------------------------------------- videos
  /// Newest first. [following]: only people I follow. [before]: older page.
  Future<List<WatchClip>> feed(
          {bool following = false, String? riwaya, DateTime? before, FeedFilter filter = const FeedFilter()}) =>
      _call(() async {
        final res = await _dio.get<Object?>('/watch/feed', queryParameters: <String, dynamic>{
          'scope': following ? 'following' : 'all',
          if ((riwaya ?? filter.riwaya) != null) 'riwaya': riwaya ?? filter.riwaya,
          if (filter.surah != null) 'surah': filter.surah,
          if (filter.young) 'young': true,
          if (before != null) 'before': before.toUtc().toIso8601String(),
        });
        return asJsonList(res.data).map(WatchClip.fromJson).toList();
      });

  /// Verified text of the verses a clip recites (Hafs only), with the translation for [lang].
  Future<VersePassage> verses({required int surah, required int first, required int last, required String riwaya,
          required String lang}) =>
      _call(() async {
        final res = await _dio.get<Object?>('/quran/verses', queryParameters: <String, dynamic>{
          'surah': surah,
          'first': first,
          'last': last,
          'riwaya': riwaya,
          'lang': lang,
        });
        return VersePassage.fromJson(asJson(res.data));
      });

  Future<List<ClipCollection>> collections() => _call(() async {
        final res = await _dio.get<Object?>('/watch/collections');
        return asJsonList(res.data).map(ClipCollection.fromJson).toList();
      });

  Future<List<WatchClip>> collectionClips(String id) => _call(() async {
        final res = await _dio.get<Object?>('/watch/collections/${Uri.encodeComponent(id)}/clips');
        return asJsonList(res.data).map(WatchClip.fromJson).toList();
      });

  Future<List<Creator>> verifiedCreators() => _call(() async {
        final res = await _dio.get<Object?>('/watch/creators');
        return asJsonList(res.data).map(Creator.fromJson).toList();
      });

  /// People who put videos in Talents, latest video first. [before]: older page.
  Future<List<TalentEntry>> talents({DateTime? before}) => _call(() async {
        final res = await _dio.get<Object?>('/watch/talents', queryParameters: <String, dynamic>{
          if (before != null) 'before': before.toUtc().toIso8601String(),
        });
        return asJsonList(res.data).map(TalentEntry.fromJson).toList();
      });

  /// Shows my video on the Talents page, or takes it off (it stays in the feed).
  Future<WatchClip> setInTalents(String id, {required bool on}) => _call(() async {
        final res = await _dio.put<Object?>('${_clip(id)}/talents', data: <String, dynamic>{'in_talents': on});
        return WatchClip.fromJson(asJson(res.data));
      });

  Future<List<WatchClip>> myClips() => _call(() async {
        final res = await _dio.get<Object?>('/watch/clips/mine');
        return asJsonList(res.data).map(WatchClip.fromJson).toList();
      });

  Future<WatchClip> clip(String id) => _call(() async {
        final res = await _dio.get<Object?>(_clip(id));
        return WatchClip.fromJson(asJson(res.data));
      });

  /// Describes the video; returns the clip and the URL its pieces go to.
  Future<(WatchClip, String)> createClip({
    required String title,
    required String riwaya,
    required int length,
    String description = '',
    int? surah,
    int? ayahFrom,
    int? ayahTo,
    bool featuresMinor = false,
    bool private = false,
    bool inTalents = false,
  }) =>
      _call(() async {
        final res = await _dio.post<Object?>('/watch/clips', data: <String, dynamic>{
          'private': private,
          'in_talents': inTalents,
          'title': title,
          'description': description,
          'riwaya': riwaya,
          'upload_length': length,
          if (surah != null) 'surah': surah,
          if (ayahFrom != null) 'ayah_from': ayahFrom,
          if (ayahTo != null) 'ayah_to': ayahTo,
          'features_minor': featuresMinor,
          if (featuresMinor) 'consent': _consent,
        });
        final j = asJson(res.data);
        return (WatchClip.fromJson(jMap(j, 'clip')), jString(j, 'upload_url'));
      });

  /// Sends the video in resumable pieces to the URL [createClip] gave.
  TusUploader uploader(String url) => TusUploader(ClipTusTransport(_dio, url));

  /// Private: for the author only. Public: the team listens first, then everyone sees it.
  Future<WatchClip> setVisibility(String id, {required bool private}) => _call(() async {
        final res = await _dio.put<Object?>('${_clip(id)}/visibility', data: <String, dynamic>{'private': private});
        return WatchClip.fromJson(asJson(res.data));
      });

  Future<void> deleteClip(String id) => _call(() => _dio.delete<Object?>(_clip(id)));

  Future<int> view(String id) => _call(() async {
        final res = await _dio.post<Object?>('${_clip(id)}/view');
        return jInt(asJson(res.data), 'count');
      });

  Future<int> like(String id, {required bool on}) => _call(() async {
        final res = on
            ? await _dio.post<Object?>('${_clip(id)}/like')
            : await _dio.delete<Object?>('${_clip(id)}/like');
        return jInt(asJson(res.data), 'count');
      });

  Future<void> save(String id, {required bool on}) => _call(() async {
        on ? await _dio.post<Object?>('${_clip(id)}/save') : await _dio.delete<Object?>('${_clip(id)}/save');
      });

  Future<List<ClipComment>> comments(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_clip(id)}/comments');
        return asJsonList(res.data).map(ClipComment.fromJson).toList();
      });

  Future<ClipComment> addComment(String id, String body) => _call(() async {
        final res = await _dio.post<Object?>('${_clip(id)}/comments', data: <String, dynamic>{'body': body});
        return ClipComment.fromJson(asJson(res.data));
      });

  Future<void> deleteComment(String commentId) =>
      _call(() => _dio.delete<Object?>('/watch/comments/${Uri.encodeComponent(commentId)}'));

  Future<void> report(String id, String reason) =>
      _call(() => _dio.post<Object?>('${_clip(id)}/report', data: <String, dynamic>{'reason': reason}));

  // ---------------------------------------------------------------- creators
  Future<Creator> creator(String userId) => _call(() async {
        final res = await _dio.get<Object?>(_creator(userId));
        return Creator.fromJson(asJson(res.data));
      });

  Future<List<WatchClip>> creatorClips(String userId) => _call(() async {
        final res = await _dio.get<Object?>('${_creator(userId)}/clips');
        return asJsonList(res.data).map(WatchClip.fromJson).toList();
      });

  Future<Creator> follow(String userId, {required bool on}) => _call(() async {
        final res = on
            ? await _dio.post<Object?>('${_creator(userId)}/follow')
            : await _dio.delete<Object?>('${_creator(userId)}/follow');
        return Creator.fromJson(asJson(res.data));
      });

  Future<Creator> updateMyBio(String bio) => _call(() async {
        final res = await _dio.put<Object?>('/watch/creators/me', data: <String, dynamic>{'bio': bio});
        return Creator.fromJson(asJson(res.data));
      });

  // ---------------------------------------------------------------- search
  /// Talents, videos and recitals for the words typed ("comment prier", "Al Badri").
  Future<SearchResult> search(String q) => _call(() async {
        final res = await _dio.get<Object?>('/search', queryParameters: <String, dynamic>{'q': q});
        return SearchResult.fromJson(asJson(res.data));
      });

  /// Members by name, to invite them.
  Future<List<Person>> people(String q) => _call(() async {
        final res = await _dio.get<Object?>('/search/people', queryParameters: <String, dynamic>{'q': q});
        return asJsonList(res.data).map(Person.fromJson).toList();
      });

  // ---------------------------------------------------------------- recitals
  Future<List<Recital>> recitals({String scope = 'open'}) => _call(() async {
        final res = await _dio.get<Object?>('/recitals', queryParameters: <String, dynamic>{'scope': scope});
        return asJsonList(res.data).map(Recital.fromJson).toList();
      });

  Future<Recital> recital(String id) => _call(() async {
        final res = await _dio.get<Object?>(_r(id));
        return Recital.fromJson(asJson(res.data));
      });

  Future<Recital> createRecital({
    required String title,
    required DateTime scheduledAt,
    required String riwaya,
    required RecitalAudience audience,
    required int capacity,
    required SpeakPolicy speakPolicy,
    String description = '',
    String broadcast = 'phone',
    bool keepReplay = false,
  }) =>
      _call(() async {
        final res = await _dio.post<Object?>('/recitals', data: <String, dynamic>{
          'title': title,
          'description': description,
          'scheduled_at': scheduledAt.toUtc().toIso8601String(),
          'riwaya': riwaya,
          'audience': audience.wire,
          'capacity': capacity,
          'speak_policy': speakPolicy.wire,
          'broadcast': broadcast,
          'keep_replay': keepReplay,
        });
        return Recital.fromJson(asJson(res.data));
      });

  /// Where the host sends the recital (secret). Not cached.
  Future<RecitalIngest> ingest(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/ingest');
        return RecitalIngest.fromJson(asJson(res.data));
      });

  Future<Recital> settings(String id, Map<String, dynamic> changes) => _call(() async {
        final res = await _dio.put<Object?>('${_r(id)}/settings', data: changes);
        return Recital.fromJson(asJson(res.data));
      });

  Future<RecitalGuests> guests(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/guests');
        return RecitalGuests.fromJson(asJson(res.data));
      });

  /// Invite people by name (five at most per recital).
  Future<RecitalGuests> inviteGuests(String id, List<String> userIds) => _call(() async {
        final res = await _dio.post<Object?>('${_r(id)}/guests', data: <String, dynamic>{'user_ids': userIds});
        return RecitalGuests.fromJson(asJson(res.data));
      });

  Future<Recital> newInviteCode(String id) => _call(() async {
        final res = await _dio.post<Object?>('${_r(id)}/invite-code');
        return Recital.fromJson(asJson(res.data));
      });

  Future<Recital> join(String id, {String? inviteCode}) => _call(() async {
        final res = await _dio.post<Object?>('${_r(id)}/join',
            data: inviteCode == null ? null : <String, dynamic>{'invite_code': inviteCode});
        return Recital.fromJson(asJson(res.data));
      });

  Future<Recital> joinByCode(String code) => _call(() async {
        final res = await _dio.post<Object?>('/recitals/join', data: <String, dynamic>{'invite_code': code});
        return Recital.fromJson(asJson(res.data));
      });

  Future<void> leave(String id) => _call(() => _dio.post<Object?>('${_r(id)}/leave'));
  Future<void> start(String id) => _call(() => _dio.post<Object?>('${_r(id)}/start'));
  Future<void> end(String id) => _call(() => _dio.post<Object?>('${_r(id)}/end'));
  Future<void> setRecitation(String id, {required bool active}) =>
      _call(() => _dio.put<Object?>('${_r(id)}/recitation', data: <String, dynamic>{'active': active}));
  /// Lights my Light (once) and makes [taps] lights twinkle for everyone; returns the new total.
  Future<int?> light(String id, {int taps = 1}) => _call(() async {
        final res = await _dio.post<Object?>('${_r(id)}/light', data: <String, dynamic>{'taps': taps});
        return jIntOrNull(asJson(res.data), 'sparkles');
      });

  Future<Playback> playback(String id, {String? renew}) => _call(() async {
        final res = await _dio.post<Object?>('${_r(id)}/playback',
            data: renew == null ? null : <String, dynamic>{'renew': renew});
        return Playback.fromJson(asJson(res.data));
      });

  Future<void> heartbeat(String id, String token) =>
      _call(() => _dio.post<Object?>('${_r(id)}/heartbeat', data: <String, dynamic>{'token': token}));

  Future<void> askToSpeak(String id, {String note = '', bool forMinor = false}) =>
      _call(() => _dio.post<Object?>('${_r(id)}/speak', data: <String, dynamic>{
            'note': note,
            'for_minor': forMinor,
            if (forMinor) 'consent': _consent,
          }));

  /// For a child: the parent or guardian accepts, with consent (heard with the camera off).
  Future<void> acceptInvitation(String id, {bool forMinor = false}) => _call(() => _dio.post<Object?>(
      '${_r(id)}/speak/accept',
      data: forMinor ? <String, dynamic>{'for_minor': true, 'consent': _consent} : null));
  Future<GuestIngest> guestIngest(String id) => _call(() async {
        final res = await _dio.post<Object?>('${_r(id)}/speak/ingest');
        return GuestIngest.fromJson(asJson(res.data));
      });
  /// I just turned my microphone or camera on or off while sending: the others are told.
  Future<void> setMedia(String id, {required bool mic, required bool camera}) => _call(
      () => _dio.put<Object?>('${_r(id)}/media', data: <String, dynamic>{'mic': mic, 'camera': camera}));
  Future<void> stopSpeaking(String id) => _call(() => _dio.delete<Object?>('${_r(id)}/speak'));

  Future<List<Speaker>> speakers(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/speakers');
        return asJsonList(res.data).map(Speaker.fromJson).toList();
      });

  /// accept, refuse, mute, unmute, remove.
  Future<void> decideSpeaker(String id, String requestId, String action) => _call(() => _dio.put<Object?>(
      '${_r(id)}/speakers/${Uri.encodeComponent(requestId)}',
      data: <String, dynamic>{'action': action}));

  Future<void> inviteSpeaker(String id, String userId) => _call(
      () => _dio.post<Object?>('${_r(id)}/speakers/invite', data: <String, dynamic>{'user_id': userId}));

  Future<ChatPage> chat(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/chat');
        return ChatPage.fromJson(asJson(res.data));
      });

  Future<void> sendChat(String id, String body) =>
      _call(() => _dio.post<Object?>('${_r(id)}/chat', data: <String, dynamic>{'body': body}));

  Future<void> deleteChat(String id, String messageId) =>
      _call(() => _dio.delete<Object?>('${_r(id)}/chat/${Uri.encodeComponent(messageId)}'));

  Future<List<AudienceMember>> audience(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/audience');
        return asJsonList(res.data).map(AudienceMember.fromJson).toList();
      });

  Future<void> ban(String id, String userId, {String reason = ''}) => _call(() =>
      _dio.post<Object?>('${_r(id)}/bans', data: <String, dynamic>{'user_id': userId, 'reason': reason}));

  Future<List<TakenOut>> bans(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/bans');
        return asJsonList(res.data).map(TakenOut.fromJson).toList();
      });

  Future<void> unban(String id, String userId) =>
      _call(() => _dio.delete<Object?>('${_r(id)}/bans/${Uri.encodeComponent(userId)}'));

  Future<void> addModerator(String id, String userId) =>
      _call(() => _dio.post<Object?>('${_r(id)}/moderators', data: <String, dynamic>{'user_id': userId}));

  // ---- contests

  Future<Contest> contest(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/contest');
        return Contest.fromJson(asJson(res.data));
      });

  Future<void> _contest(String id, Map<String, dynamic> data) =>
      _call(() => _dio.post<Object?>('${_r(id)}/contest', data: data));

  /// start, turn (nobody: every microphone is free), finish, open, close, winner or cancel.
  Future<void> contestAction(String id, String action, {String? candidate}) =>
      _contest(id, <String, dynamic>{'action': action, if (candidate != null) 'candidate': candidate});

  Future<void> inviteToContest(String id, List<String> userIds) =>
      _contest(id, <String, dynamic>{'action': 'invite', 'ids': userIds});

  Future<void> voteInContest(String id, {required String candidate, required int score, String comment = ''}) =>
      _contest(id, <String, dynamic>{'action': 'vote', 'candidate': candidate, 'score': score, 'comment': comment});

  // ---- main stage: co-host, Surprise, highlights

  Future<List<StageInvitation>> invitations() => _call(() async {
        final res = await _dio.get<Object?>('/recitals/invitations');
        return asJsonList(res.data).map(StageInvitation.fromJson).toList();
      });

  Future<void> inviteCohost(String id, String userId) =>
      _call(() => _dio.put<Object?>('${_r(id)}/cohost', data: <String, dynamic>{'user_id': userId}));

  Future<void> acceptCohost(String id) => _call(() => _dio.post<Object?>('${_r(id)}/cohost/accept'));

  Future<void> removeCohost(String id) => _call(() => _dio.delete<Object?>('${_r(id)}/cohost'));

  Future<List<SurpriseCandidate>> surpriseCandidates(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/surprise/candidates');
        return asJsonList(res.data).map(SurpriseCandidate.fromJson).toList();
      });

  Future<void> surprise(String id, String userId, {String note = ''}) => _call(() => _dio
      .post<Object?>('${_r(id)}/surprise', data: <String, dynamic>{'user_id': userId, 'note': note}));

  Future<List<Highlight>> highlights(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_r(id)}/highlights');
        return asJsonList(res.data).map(Highlight.fromJson).toList();
      });

  Future<void> markHighlight(String id, String title) =>
      _call(() => _dio.post<Object?>('${_r(id)}/highlights', data: <String, dynamic>{'title': title}));
}

final watchRepositoryProvider = Provider<WatchRepository>((ref) => WatchRepository(ref.watch(dioProvider)));

/// tus for a video: the server gave the upload URL when the clip was created.
class ClipTusTransport extends DioTusTransport {
  ClipTusTransport(super.dio, this.url);

  final String url;

  @override
  Future<String> create(String submissionId, int length) async => url;
}

/// Lets the person choose a video from the phone. Null if cancelled.
typedef VideoPicker = Future<UploadSource?> Function();

final videoPickerProvider = Provider<VideoPicker>((ref) => () async {
      final result = await FilePicker.pickFiles(type: FileType.video, withData: kIsWeb);
      if (kIsWeb) {
        final bytes = result?.files.single.bytes;
        return bytes == null ? null : BytesUploadSource(bytes);
      }
      final path = result?.files.single.path;
      return path == null ? null : FileUploadSource(path);
    });

/// A video just filmed. Read piece by piece: on the web the browser keeps the file, so a long
/// video never fills the phone's memory.
class XFileUploadSource implements UploadSource {
  XFileUploadSource(this.file, this.length);

  final XFile file;

  @override
  final int length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final end = (offset + length).clamp(0, this.length);
    final out = BytesBuilder(copy: false);
    await for (final part in file.openRead(offset, end)) {
      out.add(part);
    }
    return out.takeBytes();
  }
}

/// Opens the phone's camera and returns the video filmed. Null if cancelled.
final videoCameraProvider = Provider<VideoPicker>((ref) => () async {
      final file = await ImagePicker().pickVideo(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        maxDuration: const Duration(minutes: 10),
      );
      return file == null ? null : XFileUploadSource(file, await file.length());
    });
