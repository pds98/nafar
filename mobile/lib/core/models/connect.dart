import 'json.dart';

/// Nafar Connect: the international community. Rooms are listed by name and
/// lives by time: never by size, audience or likes. During a recitation the
/// server sends no counters (null): only the silent Light remains.
enum RoomKind { family, community, regional }

RoomKind _kind(String raw) => switch (raw) {
      'family' => RoomKind.family,
      'regional' => RoomKind.regional,
      _ => RoomKind.community,
    };

enum MemberRole { owner, moderator, member }

MemberRole? _role(String? raw) => switch (raw) {
      'owner' => MemberRole.owner,
      'moderator' => MemberRole.moderator,
      'member' => MemberRole.member,
      _ => null,
    };

enum RoomLiveStatus { pendingReview, scheduled, live, ended, rejected }

RoomLiveStatus _liveStatus(String raw) => switch (raw) {
      'pending_review' => RoomLiveStatus.pendingReview,
      'live' => RoomLiveStatus.live,
      'ended' => RoomLiveStatus.ended,
      'rejected' => RoomLiveStatus.rejected,
      _ => RoomLiveStatus.scheduled,
    };

/// Reasons a member can give when reporting (server values).
const reportReasons = <String>[
  'spam',
  'harassment',
  'hate',
  'inappropriate',
  'minor_safety',
  'other',
];

class ConnectProfile {
  const ConnectProfile({
    required this.displayName,
    required this.region,
    required this.banned,
    this.statusReason = '',
  });

  factory ConnectProfile.fromJson(Json j) => ConnectProfile(
        displayName: jString(j, 'display_name'),
        region: jString(j, 'region'),
        banned: jString(j, 'status') == 'banned',
        statusReason: jString(j, 'status_reason'),
      );

  final String displayName;
  final String region;
  final bool banned;
  final String statusReason;
}

class Room {
  const Room({
    required this.id,
    required this.kind,
    required this.name,
    this.description = '',
    this.language = 'fr',
    this.region,
    this.isPrivate = false,
    this.membersCanHost = false,
    this.status = 'active',
    this.statusReason = '',
    this.memberCount = 0,
    this.liveNow = false,
    this.myRole,
    this.inviteCode,
  });

  factory Room.fromJson(Json j) => Room(
        id: jString(j, 'id'),
        kind: _kind(jString(j, 'kind')),
        name: jString(j, 'name'),
        description: jString(j, 'description'),
        language: jString(j, 'language', 'fr'),
        region: jStringOrNull(j, 'region'),
        isPrivate: jBool(j, 'is_private'),
        membersCanHost: jBool(j, 'members_can_host'),
        status: jString(j, 'status', 'active'),
        statusReason: jString(j, 'status_reason'),
        memberCount: jInt(j, 'member_count'),
        liveNow: jBool(j, 'live_now'),
        myRole: _role(jStringOrNull(j, 'my_role')),
        inviteCode: jStringOrNull(j, 'invite_code'),
      );

  final String id;
  final RoomKind kind;
  final String name;
  final String description;
  final String language;
  final String? region;
  final bool isPrivate;
  final bool membersCanHost;
  final String status;
  final String statusReason;
  final int memberCount;
  final bool liveNow;
  final MemberRole? myRole;
  final String? inviteCode;

  bool get isMember => myRole != null;
  bool get isModerator =>
      myRole == MemberRole.owner || myRole == MemberRole.moderator;
  bool get active => status == 'active';
  bool get canHost =>
      active &&
      (isModerator || (myRole == MemberRole.member && membersCanHost));
}

class Post {
  const Post({
    required this.id,
    this.authorId = '',
    required this.authorName,
    required this.body,
    required this.createdAt,
    this.hidden = false,
    this.likes = 0,
    this.likedByMe = false,
    this.mine = false,
  });

  factory Post.fromJson(Json j) => Post(
        id: jString(j, 'id'),
        authorId: jString(j, 'author_id'),
        authorName: jString(j, 'author_name'),
        body: jString(j, 'body'),
        createdAt: jDate(j, 'created_at') ?? DateTime.now(),
        hidden: jString(j, 'status') == 'hidden',
        likes: jInt(j, 'likes'),
        likedByMe: jBool(j, 'liked_by_me'),
        mine: jBool(j, 'mine'),
      );

  final String id;
  final String authorId;
  final String authorName;
  final String body;
  final DateTime createdAt;

  /// Hidden after several reports, until a moderator looks at it.
  final bool hidden;
  final int likes;
  final bool likedByMe;
  final bool mine;
}

class RoomLive {
  const RoomLive({
    required this.id,
    required this.roomId,
    required this.roomName,
    required this.hostName,
    required this.title,
    required this.scheduledAt,
    required this.status,
    this.featuresMinor = false,
    this.reviewNote = '',
    this.recitationActive = false,
    this.viewers,
    this.likes,
    this.lights,
    this.likedByMe = false,
    this.litByMe = false,
    this.canHost = false,
    this.canModerate = false,
    this.simulated = true,
  });

  factory RoomLive.fromJson(Json j) => RoomLive(
        id: jString(j, 'id'),
        roomId: jString(j, 'room_id'),
        roomName: jString(j, 'room_name'),
        hostName: jString(j, 'host_name'),
        title: jString(j, 'title'),
        scheduledAt: jDate(j, 'scheduled_at') ?? DateTime.now(),
        status: _liveStatus(jString(j, 'status')),
        featuresMinor: jBool(j, 'features_minor'),
        reviewNote: jString(j, 'review_note'),
        recitationActive: jBool(j, 'recitation_active'),
        viewers: jIntOrNull(j, 'viewers'),
        likes: jIntOrNull(j, 'likes'),
        lights: jIntOrNull(j, 'lights'),
        likedByMe: jBool(j, 'liked_by_me'),
        litByMe: jBool(j, 'lit_by_me'),
        canHost: jBool(j, 'can_host'),
        canModerate: jBool(j, 'can_moderate'),
        simulated: j['simulated'] != false,
      );

  final String id;
  final String roomId;
  final String roomName;
  final String hostName;
  final String title;
  final DateTime scheduledAt;
  final RoomLiveStatus status;
  final bool featuresMinor;
  final String reviewNote;
  final bool recitationActive;

  /// Null during a recitation (no counter is shown).
  final int? viewers;
  final int? likes;
  final int? lights;
  final bool likedByMe;
  final bool litByMe;
  final bool canHost;
  final bool canModerate;
  final bool simulated;

  bool get onAir => status == RoomLiveStatus.live;
  bool get open =>
      status == RoomLiveStatus.pendingReview ||
      status == RoomLiveStatus.scheduled ||
      status == RoomLiveStatus.live;
}
