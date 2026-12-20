import 'json.dart';

/// One line in the bell. The text is written here, in the reader's language, from [kind] and [params].
class AppNotification {
  const AppNotification({
    required this.id,
    required this.kind,
    required this.params,
    required this.read,
    required this.createdAt,
  });

  factory AppNotification.fromJson(Json j) => AppNotification(
        id: jString(j, 'id'),
        kind: jString(j, 'kind'),
        params: j['params'] is Map ? Map<String, dynamic>.from(j['params'] as Map) : const <String, dynamic>{},
        read: j['read'] == true,
        createdAt: jDate(j, 'created_at') ?? DateTime.now(),
      );

  /// live_followed, clip_followed, reminder_recital, reminder_event, invitation.
  final String kind;
  final String id;
  final Map<String, dynamic> params;
  final bool read;
  final DateTime createdAt;

  String p(String key) => params[key]?.toString() ?? '';
}

class NotificationPage {
  const NotificationPage({required this.unread, required this.items});

  factory NotificationPage.fromJson(Json j) => NotificationPage(
        unread: jInt(j, 'unread'),
        items: jList(j, 'items').map(AppNotification.fromJson).toList(),
      );

  static const empty = NotificationPage(unread: 0, items: <AppNotification>[]);

  final int unread;
  final List<AppNotification> items;
}

/// What a person wants to hear about.
class NotificationPrefs {
  const NotificationPrefs({this.lives = true, this.clips = true, this.reminders = true, this.invitations = true});

  factory NotificationPrefs.fromJson(Json j) => NotificationPrefs(
        lives: j['lives'] != false,
        clips: j['clips'] != false,
        reminders: j['reminders'] != false,
        invitations: j['invitations'] != false,
      );

  final bool lives;
  final bool clips;
  final bool reminders;
  final bool invitations;

  Json toJson() => <String, dynamic>{'lives': lives, 'clips': clips, 'reminders': reminders, 'invitations': invitations};

  NotificationPrefs copyWith({bool? lives, bool? clips, bool? reminders, bool? invitations}) => NotificationPrefs(
        lives: lives ?? this.lives,
        clips: clips ?? this.clips,
        reminders: reminders ?? this.reminders,
        invitations: invitations ?? this.invitations,
      );
}
