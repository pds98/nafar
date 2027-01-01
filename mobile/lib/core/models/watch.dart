import 'json.dart';

/// Nafar Watch: recitation videos and community recitals. Mirror of the
/// `/watch` and `/recitals` schemas in backend/openapi.json.
///
/// No ranking anywhere: feeds and listings are ordered by time only.

enum ClipStatus { uploading, processing, pendingReview, published, private, rejected, removed }

ClipStatus _clipStatus(String s) => switch (s) {
      'uploading' => ClipStatus.uploading,
      'processing' => ClipStatus.processing,
      'pending_review' => ClipStatus.pendingReview,
      'published' => ClipStatus.published,
      'private' => ClipStatus.private,
      'rejected' => ClipStatus.rejected,
      _ => ClipStatus.removed,
    };

class WatchClip {
  const WatchClip({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.authorVerified,
    required this.title,
    required this.description,
    required this.riwaya,
    required this.surah,
    required this.surahName,
    required this.ayahFrom,
    required this.ayahTo,
    required this.region,
    required this.featuresMinor,
    required this.audioOnly,
    required this.durationS,
    required this.status,
    required this.statusReason,
    required this.videoUrl,
    required this.posterUrl,
    required this.views,
    required this.likes,
    required this.comments,
    required this.likedByMe,
    required this.savedByMe,
    required this.followingAuthor,
    required this.canManage,
    required this.publishedAt,
    this.recitalId,
    this.kind = 'upload',
    this.isPrivate = false,
    this.inTalents = false,
  });

  factory WatchClip.fromJson(Json j) => WatchClip(
        id: jString(j, 'id'),
        authorId: jString(j, 'author_id'),
        authorName: jString(j, 'author_name'),
        authorVerified: j['author_verified'] == true,
        title: jString(j, 'title'),
        description: jString(j, 'description'),
        riwaya: jString(j, 'riwaya', 'hafs'),
        surah: jIntOrNull(j, 'surah'),
        surahName: jStringOrNull(j, 'surah_name'),
        ayahFrom: jIntOrNull(j, 'ayah_from'),
        ayahTo: jIntOrNull(j, 'ayah_to'),
        region: jString(j, 'region'),
        featuresMinor: j['features_minor'] == true,
        audioOnly: j['audio_only'] == true,
        durationS: (j['duration_s'] as num?)?.toDouble(),
        status: _clipStatus(jString(j, 'status')),
        statusReason: jString(j, 'status_reason'),
        videoUrl: jStringOrNull(j, 'video_url'),
        posterUrl: jStringOrNull(j, 'poster_url'),
        views: jInt(j, 'views'),
        likes: jInt(j, 'likes'),
        comments: jInt(j, 'comments'),
        likedByMe: j['liked_by_me'] == true,
        savedByMe: j['saved_by_me'] == true,
        followingAuthor: j['following_author'] == true,
        canManage: j['can_manage'] == true,
        publishedAt: jDate(j, 'published_at'),
        recitalId: jStringOrNull(j, 'recital_id'),
        kind: jString(j, 'kind', j['recital_id'] != null ? 'replay' : 'upload'),
        isPrivate: j['private'] == true,
        inTalents: j['in_talents'] == true,
      );

  final String id;
  final String authorId;
  final String authorName;
  final bool authorVerified;
  final String title;
  final String description;
  final String riwaya;
  final int? surah;
  final String? surahName;
  final int? ayahFrom;
  final int? ayahTo;
  final String region;
  final bool featuresMinor;
  final bool audioOnly;
  final double? durationS;
  final ClipStatus status;
  final String statusReason;
  final String? videoUrl;
  final String? posterUrl;
  final int views;
  final int likes;
  final int comments;
  final bool likedByMe;
  final bool savedByMe;
  final bool followingAuthor;
  final bool canManage;
  final DateTime? publishedAt;

  /// The replay of this recital (reviewed by the team like any video).
  final String? recitalId;

  /// upload, replay (a whole recital) or highlight (a strong moment cut from the replay).
  final String kind;

  /// Kept for its author only (no review); can be offered to everyone later.
  final bool isPrivate;

  /// Its author also shows it on the Talents page (once published).
  final bool inTalents;
  bool get isReplay => kind == 'replay';
  bool get isHighlight => kind == 'highlight';

  /// "Al-Mulk · 1–5".
  String? get reference {
    if (surahName == null) return null;
    if (ayahFrom == null) return surahName;
    return ayahTo != null && ayahTo != ayahFrom
        ? '$surahName · $ayahFrom–$ayahTo'
        : '$surahName · $ayahFrom';
  }

  WatchClip copyWith({
    int? likes,
    bool? likedByMe,
    bool? savedByMe,
    int? views,
    int? comments,
    bool? followingAuthor,
  }) =>
      WatchClip(
        id: id,
        authorId: authorId,
        authorName: authorName,
        authorVerified: authorVerified,
        title: title,
        description: description,
        riwaya: riwaya,
        surah: surah,
        surahName: surahName,
        ayahFrom: ayahFrom,
        ayahTo: ayahTo,
        region: region,
        featuresMinor: featuresMinor,
        audioOnly: audioOnly,
        durationS: durationS,
        status: status,
        statusReason: statusReason,
        videoUrl: videoUrl,
        posterUrl: posterUrl,
        views: views ?? this.views,
        likes: likes ?? this.likes,
        comments: comments ?? this.comments,
        likedByMe: likedByMe ?? this.likedByMe,
        savedByMe: savedByMe ?? this.savedByMe,
        followingAuthor: followingAuthor ?? this.followingAuthor,
        canManage: canManage,
        publishedAt: publishedAt,
        recitalId: recitalId,
        kind: kind,
        isPrivate: isPrivate,
        inTalents: inTalents,
      );
}

class ClipComment {
  const ClipComment({
    required this.id,
    required this.userId,
    required this.displayName,
    required this.body,
    required this.createdAt,
    required this.canDelete,
  });

  factory ClipComment.fromJson(Json j) => ClipComment(
        id: jString(j, 'id'),
        userId: jString(j, 'user_id'),
        displayName: jString(j, 'display_name'),
        body: jString(j, 'body'),
        createdAt: jDate(j, 'created_at') ?? DateTime.now(),
        canDelete: j['can_delete'] == true,
      );

  final String id;
  final String userId;
  final String displayName;
  final String body;
  final DateTime createdAt;
  final bool canDelete;
}

/// A person on the Talents page with their latest talent videos.
class TalentEntry {
  const TalentEntry({required this.creator, required this.clips, required this.latestAt});

  factory TalentEntry.fromJson(Json j) => TalentEntry(
        creator: Creator.fromJson(jMap(j, 'creator')),
        clips: jList(j, 'clips').map(WatchClip.fromJson).toList(),
        latestAt: jDate(j, 'latest_at'),
      );

  final Creator creator;
  final List<WatchClip> clips;
  final DateTime? latestAt;
}

class Creator {
  const Creator({
    required this.userId,
    required this.displayName,
    required this.region,
    required this.bio,
    required this.verified,
    required this.discoveredNote,
    required this.followers,
    required this.clips,
    required this.following,
    required this.isMe,
    this.blocked = false,
  });

  factory Creator.fromJson(Json j) => Creator(
        userId: jString(j, 'user_id'),
        displayName: jString(j, 'display_name'),
        region: jString(j, 'region'),
        bio: jString(j, 'bio'),
        verified: j['verified'] == true,
        discoveredNote: jString(j, 'discovered_note'),
        followers: jInt(j, 'followers'),
        clips: jInt(j, 'clips'),
        following: j['following'] == true,
        isMe: j['is_me'] == true,
        blocked: j['blocked'] == true,
      );

  final String userId;
  final String displayName;
  final String region;
  final String bio;
  final bool verified;
  final String discoveredNote;
  final int followers;
  final int clips;
  final bool following;
  final bool isMe;

  /// I blocked this person.
  final bool blocked;

  /// Two letters for the round avatar (no photo: faces are never needed).
  String get initials {
    final parts = displayName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '·';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }
}

String initialsOf(String name) => Creator(
      userId: '',
      displayName: name,
      region: '',
      bio: '',
      verified: false,
      discoveredNote: '',
      followers: 0,
      clips: 0,
      following: false,
      isMe: false,
    ).initials;

enum RecitalStatus { scheduled, live, ended, cancelled }

enum RecitalAudience { public, followers, invite }

enum SpeakPolicy { none, request, invited }

enum SeatState { seated, waiting }

enum SpeakStatus { pending, invited, onStage, refused, done, cancelled }

RecitalStatus _recitalStatus(String s) => switch (s) {
      'live' => RecitalStatus.live,
      'ended' => RecitalStatus.ended,
      'cancelled' => RecitalStatus.cancelled,
      _ => RecitalStatus.scheduled,
    };

RecitalAudience parseRecitalAudience(String s) => switch (s) {
      'followers' => RecitalAudience.followers,
      'invite' => RecitalAudience.invite,
      _ => RecitalAudience.public,
    };

SpeakPolicy parseSpeakPolicy(String s) => switch (s) {
      'none' => SpeakPolicy.none,
      'invited' => SpeakPolicy.invited,
      _ => SpeakPolicy.request,
    };

SpeakStatus? _speakStatus(String? s) => switch (s) {
      'pending' => SpeakStatus.pending,
      'invited' => SpeakStatus.invited,
      'on_stage' => SpeakStatus.onStage,
      'refused' => SpeakStatus.refused,
      'done' => SpeakStatus.done,
      'cancelled' => SpeakStatus.cancelled,
      _ => null,
    };

extension RecitalAudienceWire on RecitalAudience {
  String get wire => name;
}

extension SpeakPolicyWire on SpeakPolicy {
  String get wire => name;
}

class Recital {
  const Recital({
    required this.id,
    required this.hostId,
    required this.hostName,
    required this.title,
    required this.description,
    required this.scheduledAt,
    required this.riwaya,
    required this.audience,
    required this.capacity,
    required this.seatsTaken,
    required this.waiting,
    required this.speakPolicy,
    required this.status,
    required this.recitationActive,
    required this.entriesClosed,
    required this.slowModeS,
    required this.blockedWords,
    required this.inviteCode,
    required this.lights,
    required this.litByMe,
    this.sparkles,
    this.online,
    this.hostMic = true,
    this.hostCamera = true,
    required this.mySeat,
    required this.mySpeakStatus,
    required this.canHost,
    required this.canModerate,
    bool? canEnd,
    this.endedByTeam = false,
    required this.simulated,
    this.broadcast = 'phone',
    this.keepReplay = false,
    this.replayState,
    this.replayClipId,
    this.cohostId,
    this.cohostName = '',
    this.cohostAccepted = false,
    this.isCohost = false,
    this.cohostInvitedMe = false,
    this.myInviteNote = '',
    this.contestInvite = false,
    this.mySurpriseFrom = '',
  }) : canEnd = canEnd ?? canHost;

  factory Recital.fromJson(Json j) {
    final seat = jStringOrNull(j, 'my_seat');
    final words = j['blocked_words'];
    return Recital(
      id: jString(j, 'id'),
      hostId: jString(j, 'host_id'),
      hostName: jString(j, 'host_name'),
      title: jString(j, 'title'),
      description: jString(j, 'description'),
      scheduledAt: jDate(j, 'scheduled_at') ?? DateTime.now(),
      riwaya: jString(j, 'riwaya', 'hafs'),
      audience: parseRecitalAudience(jString(j, 'audience')),
      capacity: jInt(j, 'capacity'),
      seatsTaken: jIntOrNull(j, 'seats_taken'),
      waiting: jIntOrNull(j, 'waiting'),
      speakPolicy: parseSpeakPolicy(jString(j, 'speak_policy')),
      status: _recitalStatus(jString(j, 'status')),
      recitationActive: j['recitation_active'] == true,
      entriesClosed: j['entries_closed'] == true,
      slowModeS: jInt(j, 'slow_mode_s'),
      blockedWords: words is List ? words.map((w) => w.toString()).toList() : null,
      inviteCode: jStringOrNull(j, 'invite_code'),
      lights: jIntOrNull(j, 'lights'),
      litByMe: j['lit_by_me'] == true,
      sparkles: jIntOrNull(j, 'sparkles'),
      online: jIntOrNull(j, 'online'),
      hostMic: j['host_mic'] != false,
      hostCamera: j['host_camera'] != false,
      mySeat: seat == 'seated'
          ? SeatState.seated
          : (seat == 'waiting' ? SeatState.waiting : null),
      mySpeakStatus: _speakStatus(jStringOrNull(j, 'my_speak_status')),
      canHost: j['can_host'] == true,
      canModerate: j['can_moderate'] == true,
      canEnd: j['can_end'] is bool ? j['can_end'] as bool : null,
      endedByTeam: j['ended_by_moderator'] == true,
      simulated: j['simulated'] != false,
      broadcast: jString(j, 'broadcast', 'phone'),
      keepReplay: j['keep_replay'] == true,
      replayState: jStringOrNull(j, 'replay_state'),
      replayClipId: jStringOrNull(j, 'replay_clip_id'),
      cohostId: jStringOrNull(j, 'cohost_id'),
      cohostName: jString(j, 'cohost_name'),
      cohostAccepted: j['cohost_accepted'] == true,
      isCohost: j['is_cohost'] == true,
      cohostInvitedMe: j['cohost_invited_me'] == true,
      myInviteNote: jString(j, 'my_invite_note'),
      contestInvite: j['contest_invite'] == true,
      mySurpriseFrom: jString(j, 'my_surprise_from'),
    );
  }

  /// The host, or the platform's team, who can stop any live.
  final bool canEnd;
  final bool endedByTeam;

  /// Co-host: runs the régie with the host (shown to everyone once they accept).
  final String? cohostId;
  final String cohostName;
  final bool cohostAccepted;
  final bool isCohost;
  final bool cohostInvitedMe;

  /// My invitation to the stage: the host's word, and where I was when it is a Surprise.
  final String myInviteNote;

  /// My invitation to the stage is for a contest (adults only).
  final bool contestInvite;
  final String mySurpriseFrom;

  /// 'phone' (sent from the app, WebRTC) or 'encoder' (OBS, RTMPS/SRT).
  final String broadcast;
  final bool keepReplay;

  /// Host and moderators: '', waiting, downloading, imported, none, failed.
  final String? replayState;

  /// Set once the team has published the replay.
  final String? replayClipId;

  /// How many people have the live open now (null: not on air, or hidden during a recitation).
  final int? online;

  /// What the host turned on, when sending from their phone.
  final bool hostMic;
  final bool hostCamera;

  bool get fromPhone => broadcast != 'encoder';

  final String id;
  final String hostId;
  final String hostName;
  final String title;
  final String description;
  final DateTime scheduledAt;
  final String riwaya;
  final RecitalAudience audience;
  final int capacity;

  /// Null during a recitation for the audience (no counter).
  final int? seatsTaken;
  final int? waiting;
  final SpeakPolicy speakPolicy;
  final RecitalStatus status;
  final bool recitationActive;
  final bool entriesClosed;
  final int slowModeS;
  final List<String>? blockedWords;
  final String? inviteCode;
  final int? lights;
  final bool litByMe;

  /// Running total of taps on the Light button: lights that twinkle over the picture.
  final int? sparkles;
  final SeatState? mySeat;
  final SpeakStatus? mySpeakStatus;
  final bool canHost;
  final bool canModerate;
  final bool simulated;

  bool get onAir => status == RecitalStatus.live;
  bool get open => status == RecitalStatus.scheduled || status == RecitalStatus.live;

  /// Has a place (not waiting), runs the recital, or is on stage (a Surprise guest has no place).
  bool get inside => mySeat == SeatState.seated || canModerate || mySpeakStatus == SpeakStatus.onStage;

  /// 0..1 when known.
  double? get fill => seatsTaken == null || capacity == 0 ? null : seatsTaken! / capacity;
}

class Speaker {
  const Speaker({
    required this.id,
    required this.userId,
    required this.displayName,
    required this.region,
    required this.note,
    required this.forMinor,
    required this.cameraAllowed,
    required this.status,
    required this.muted,
    this.surpriseFrom = '',
    this.whepUrl,
    this.isMe = false,
    this.micOn = true,
    this.cameraOn = true,
  });

  factory Speaker.fromJson(Json j) => Speaker(
        id: jString(j, 'id'),
        userId: jString(j, 'user_id'),
        displayName: jString(j, 'display_name'),
        region: jString(j, 'region'),
        note: jString(j, 'note'),
        forMinor: j['for_minor'] == true,
        cameraAllowed: j['camera_allowed'] == true,
        status: _speakStatus(jStringOrNull(j, 'status')) ?? SpeakStatus.pending,
        muted: j['muted'] == true,
        surpriseFrom: jString(j, 'surprise_from'),
        whepUrl: jStringOrNull(j, 'whep_url'),
        isMe: j['is_me'] == true,
        micOn: j['mic_on'] != false,
        cameraOn: j['camera_on'] != false,
      );

  /// What they turned on themselves ([muted]: the host turned their microphone off).
  final bool micOn;
  final bool cameraOn;

  /// On stage and sending from their phone: where to watch and hear them (WebRTC).
  final String? whepUrl;

  /// This row is me (my own place on stage).
  final bool isMe;

  /// Their picture may be shown: never a child's (sound only).
  bool get showsCamera => cameraAllowed && !forMinor;

  /// A Surprise guest: where they were live when invited.
  final String surpriseFrom;
  bool get isSurprise => surpriseFrom.isNotEmpty;

  final String id;
  final String userId;
  final String displayName;
  final String region;
  final String note;
  final bool forMinor;
  final bool cameraAllowed;
  final SpeakStatus status;
  final bool muted;
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.userId,
    required this.displayName,
    required this.body,
    required this.createdAt,
    required this.isHost,
    required this.canDelete,
  });

  factory ChatMessage.fromJson(Json j) => ChatMessage(
        id: jString(j, 'id'),
        userId: jString(j, 'user_id'),
        displayName: jString(j, 'display_name'),
        body: jString(j, 'body'),
        createdAt: jDate(j, 'created_at') ?? DateTime.now(),
        isHost: j['is_host'] == true,
        canDelete: j['can_delete'] == true,
      );

  final String id;
  final String userId;
  final String displayName;
  final String body;
  final DateTime createdAt;
  final bool isHost;
  final bool canDelete;
}

class ChatPage {
  const ChatPage({required this.paused, required this.slowModeS, required this.messages});

  factory ChatPage.fromJson(Json j) => ChatPage(
        paused: j['paused'] == true,
        slowModeS: jInt(j, 'slow_mode_s'),
        messages: jList(j, 'messages').map(ChatMessage.fromJson).toList(),
      );

  final bool paused;
  final int slowModeS;
  final List<ChatMessage> messages;
}

class AudienceMember {
  const AudienceMember({
    required this.userId,
    required this.displayName,
    required this.region,
    required this.seated,
    required this.isModerator,
    required this.joinedAt,
    this.online = false,
    this.hasProfile = true,
  });

  factory AudienceMember.fromJson(Json j) => AudienceMember(
        userId: jString(j, 'user_id'),
        displayName: jString(j, 'display_name'),
        region: jString(j, 'region'),
        seated: jString(j, 'seat') == 'seated',
        isModerator: j['is_moderator'] == true,
        joinedAt: jDate(j, 'joined_at') ?? DateTime.fromMillisecondsSinceEpoch(0),
        online: j['online'] == true,
        hasProfile: j['has_profile'] != false,
      );

  final String userId;
  final String displayName;
  final String region;
  final bool seated;
  final bool isModerator;
  final DateTime joinedAt;

  /// Accepted the community rules (needed to be named moderator).
  final bool hasProfile;

  /// Has the live open right now.
  final bool online;
}

/// Someone the host took out of the live: they cannot come back unless let in again.
class TakenOut {
  const TakenOut({required this.userId, required this.displayName});

  factory TakenOut.fromJson(Json j) =>
      TakenOut(userId: jString(j, 'user_id'), displayName: jString(j, 'display_name'));

  final String userId;
  final String displayName;
}

/// Feed filters chosen by the person (all optional).
class FeedFilter {
  const FeedFilter({this.riwaya, this.surah, this.young = false});

  final String? riwaya; // 'hafs' | 'warsh'
  final int? surah;
  final bool young;

  bool get active => riwaya != null || surah != null || young;
}

/// One verse of verified text (Hafs, Uthmani) with its translation of the meanings.
class Verse {
  const Verse({required this.number, required this.text, required this.translation, this.transliteration});

  factory Verse.fromJson(Json j) => Verse(
        number: jInt(j, 'number'),
        text: jString(j, 'text'),
        translation: jStringOrNull(j, 'translation'),
        transliteration: jStringOrNull(j, 'transliteration'),
      );

  final int number;
  final String text;
  final String? translation;

  /// The verse in Latin letters (Tanzil), to read along. Null in data saved before it existed.
  final String? transliteration;
}

class VersePassage {
  const VersePassage({
    required this.surah,
    required this.nameAr,
    required this.nameTranslit,
    required this.available,
    required this.source,
    required this.verses,
  });

  factory VersePassage.fromJson(Json j) => VersePassage(
        surah: jInt(j, 'surah'),
        nameAr: jString(j, 'name_ar'),
        nameTranslit: jString(j, 'name_translit'),
        available: j['available'] == true,
        source: jString(j, 'source'),
        verses: jList(j, 'verses').map(Verse.fromJson).toList(),
      );

  final int surah;
  final String nameAr;
  final String nameTranslit;

  /// False under a Warsh recitation: no verified Warsh text yet, and Hafs text is never shown instead.
  final bool available;
  final String source;
  final List<Verse> verses;
}

/// A selection made by the team, in the team's order.
class ClipCollection {
  const ClipCollection({
    required this.id,
    required this.title,
    required this.description,
    required this.clips,
    required this.preview,
  });

  factory ClipCollection.fromJson(Json j) => ClipCollection(
        id: jString(j, 'id'),
        title: jString(j, 'title'),
        description: jString(j, 'description'),
        clips: jInt(j, 'clips'),
        preview: jList(j, 'preview').map(WatchClip.fromJson).toList(),
      );

  final String id;
  final String title;
  final String description;
  final int clips;
  final List<WatchClip> preview;
}

/// Where the host sends the recital (a secret, like a password). Read each time, never stored.
/// A guest on stage: where to send my camera and microphone (a secret, never kept).
class GuestIngest {
  const GuestIngest({required this.webrtcUrl, required this.cameraAllowed});
  factory GuestIngest.fromJson(Json j) =>
      GuestIngest(webrtcUrl: jString(j, 'webrtc_url'), cameraAllowed: j['camera_allowed'] == true);
  final String webrtcUrl;

  /// False for a child: sound only, the camera stays off.
  final bool cameraAllowed;
}

class RecitalIngest {
  const RecitalIngest({required this.webrtcUrl, required this.rtmpsUrl, required this.rtmpsKey,
      required this.srtUrl, required this.srtStreamId, required this.srtPassphrase});

  factory RecitalIngest.fromJson(Json j) => RecitalIngest(
        webrtcUrl: jString(j, 'webrtc_url'),
        rtmpsUrl: jString(j, 'rtmps_url'),
        rtmpsKey: jString(j, 'rtmps_key'),
        srtUrl: jString(j, 'srt_url'),
        srtStreamId: jString(j, 'srt_stream_id'),
        srtPassphrase: jString(j, 'srt_passphrase'),
      );

  final String webrtcUrl;
  final String rtmpsUrl;
  final String rtmpsKey;
  final String srtUrl;
  final String srtStreamId;
  final String srtPassphrase;
}


/// An invitation waiting for my answer.
class StageInvitation {
  const StageInvitation({
    required this.kind,
    required this.recitalId,
    required this.recitalTitle,
    required this.hostName,
    required this.note,
    required this.surpriseFrom,
  });

  factory StageInvitation.fromJson(Json j) => StageInvitation(
        kind: jString(j, 'kind', 'stage'),
        recitalId: jString(j, 'recital_id'),
        recitalTitle: jString(j, 'recital_title'),
        hostName: jString(j, 'host_name'),
        note: jString(j, 'note'),
        surpriseFrom: jString(j, 'surprise_from'),
      );

  /// stage, surprise, contest or cohost.
  final String kind;
  final String recitalId;
  final String recitalTitle;
  final String hostName;
  final String note;
  final String surpriseFrom;
}

/// Someone live right now in a public room or another public recital.
class SurpriseCandidate {
  const SurpriseCandidate({
    required this.userId,
    required this.displayName,
    required this.region,
    required this.where,
    required this.kind,
  });

  factory SurpriseCandidate.fromJson(Json j) => SurpriseCandidate(
        userId: jString(j, 'user_id'),
        displayName: jString(j, 'display_name'),
        region: jString(j, 'region'),
        where: jString(j, 'where'),
        kind: jString(j, 'kind', 'room'),
      );

  final String userId;
  final String displayName;
  final String region;
  final String where;
  final String kind;
}

/// A strong moment marked live, cut later from the replay.
class Highlight {
  const Highlight({
    required this.id,
    required this.title,
    required this.atS,
    required this.durationS,
    required this.state,
    this.clipId,
  });

  factory Highlight.fromJson(Json j) => Highlight(
        id: jString(j, 'id'),
        title: jString(j, 'title'),
        atS: jInt(j, 'at_s'),
        durationS: jInt(j, 'duration_s'),
        state: jString(j, 'state', 'marked'),
        clipId: jStringOrNull(j, 'clip_id'),
      );

  final String id;
  final String title;
  final int atS;
  final int durationS;

  /// marked, cut, skipped or failed.
  final String state;
  final String? clipId;
}

/// A member as others see them (to invite them): name and city, never a phone.
class Person {
  const Person({required this.userId, required this.displayName, required this.region});

  factory Person.fromJson(Json j) =>
      Person(userId: jString(j, 'user_id'), displayName: jString(j, 'display_name'), region: jString(j, 'region'));

  final String userId;
  final String displayName;
  final String region;
}

/// What the search box found: talents (their page), videos and recitals. By how many words
/// match, then by date; never by views or followers.
class SearchResult {
  const SearchResult({
    this.query = '',
    this.creators = const <Creator>[],
    this.clips = const <WatchClip>[],
    this.recitals = const <Recital>[],
  });

  factory SearchResult.fromJson(Json j) => SearchResult(
        query: jString(j, 'query'),
        creators: asJsonList(j['creators']).map(Creator.fromJson).toList(),
        clips: asJsonList(j['clips']).map(WatchClip.fromJson).toList(),
        recitals: asJsonList(j['recitals']).map(Recital.fromJson).toList(),
      );

  final String query;
  final List<Creator> creators;
  final List<WatchClip> clips;
  final List<Recital> recitals;

  bool get isEmpty => creators.isEmpty && clips.isEmpty && recitals.isEmpty;
}

/// People the host invited by name to a recital, and how many more can be invited.
class RecitalGuests {
  const RecitalGuests({this.guests = const <Person>[], this.limit = 5, this.left = 5});

  factory RecitalGuests.fromJson(Json j) => RecitalGuests(
        guests: asJsonList(j['guests']).map(Person.fromJson).toList(),
        limit: jInt(j, 'limit'),
        left: jInt(j, 'left'),
      );

  final List<Person> guests;
  final int limit;
  final int left;
}

/// The steps of a contest held in a live; the live itself goes on whatever the step.
enum ContestPhase { idle, inviting, performing, finished, voting, closed, winner, cancelled }

class ContestMember {
  const ContestMember(this.id, this.name);

  final String id;
  final String name;
}

/// A contest in a live. The votes and words reach the moderators only; the members are never sorted
/// by votes.
class Contest {
  const Contest({
    required this.phase,
    this.id = '',
    this.staff = false,
    this.live = false,
    this.me = '',
    this.members = const <ContestMember>[],
    this.accepted = const <String>{},
    this.passed = const <String>{},
    this.turn,
    this.winner,
    this.voted = false,
    this.eligible = false,
    this.tallies = const <String, ({int votes, double average})>{},
    this.comments = const <({String memberId, String text})>[],
  });

  factory Contest.fromJson(Json j) {
    Set<String> ids(String key) => <String>{for (final x in (j[key] as List<dynamic>? ?? const <dynamic>[])) '$x'};
    final members = j['members'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final totals = j['totals'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    return Contest(
      id: jString(j, 'id'),
      phase: ContestPhase.values.asNameMap()[jString(j, 'phase')] ?? ContestPhase.idle,
      staff: j['staff'] == true,
      live: j['live'] == true,
      me: jString(j, 'me'),
      members: <ContestMember>[for (final e in members.entries) ContestMember(e.key, '${e.value}')],
      accepted: ids('accepted'),
      passed: ids('passed'),
      turn: jStringOrNull(j, 'turn'),
      winner: jStringOrNull(j, 'winner'),
      voted: j['voted'] == true,
      eligible: j['eligible'] == true,
      tallies: <String, ({int votes, double average})>{
        for (final e in totals.entries)
          e.key: (
            votes: ((e.value as Map<String, dynamic>)['votes'] as num).toInt(),
            average: ((e.value as Map<String, dynamic>)['average'] as num).toDouble(),
          ),
      },
      comments: <({String memberId, String text})>[
        for (final x in asJsonList(j['comments'] ?? const <dynamic>[]))
          (memberId: jString(x, 'id'), text: jString(x, 'text')),
      ],
    );
  }

  static const none = Contest(phase: ContestPhase.idle);

  final String id;
  final ContestPhase phase;
  final bool staff;

  /// The live is on air: the contest can move forward.
  final bool live;
  final String me;
  final List<ContestMember> members;
  final Set<String> accepted;
  final Set<String> passed;
  final String? turn;
  final String? winner;
  final bool voted;
  final bool eligible;
  final Map<String, ({int votes, double average})> tallies;
  final List<({String memberId, String text})> comments;

  bool get myTurn => turn != null && turn == me;
  bool get canVote => phase == ContestPhase.voting && eligible && !voted;
  String nameOf(String id) => members.where((m) => m.id == id).firstOrNull?.name ?? '';
}
