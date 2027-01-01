import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/notifications.dart';
import '../../../core/router/open_page.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../connect/data/connect_repository.dart';
import '../../group_prayer/prayer_screens.dart' show groupPrayerName, prayerMoment;
import '../../watch/presentation/watch_widgets.dart' show HomeButton;
import '../data/notifications_repository.dart';

/// The text of a notification, in the reader's language.
String notificationText(BuildContext context, AppNotification n) {
  final l10n = context.l10n;
  final title = n.p('title');
  return switch (n.kind) {
    'live_followed' => l10n.notifLiveFollowed(n.p('host_name'), title),
    'clip_followed' => n.p('kind') == 'highlight'
        ? l10n.notifHighlightFollowed(n.p('author_name'), title)
        : l10n.notifClipFollowed(n.p('author_name'), title),
    'reminder_recital' =>
      n.params['live'] == true ? l10n.notifReminderRecitalLive(title) : l10n.notifReminderRecital(title),
    _ when n.p('khatm_id').isNotEmpty => switch (n.p('step')) {
        'invited' => l10n.notifKhatmInvited(n.p('host_name'), title),
        'given' => l10n.notifKhatmGiven(n.p('host_name'), int.tryParse(n.p('juz')) ?? 1, title),
        'complete' => l10n.notifKhatmComplete(title),
        'again' => l10n.notifKhatmAgain(title),
        _ => l10n.notifKhatmClosed(n.p('host_name'), title),
      },
    _ when n.p('prayer_id').isNotEmpty => _prayerText(context, n),
    'reminder_event' when n.p('dhikr_id').isNotEmpty => switch (n.p('step')) {
        'launched' => l10n.notifDhikrLaunched(title),
        'full' => l10n.notifDhikrFull(title),
        'closed' => l10n.notifDhikrClosed(n.p('host_name'), title),
        'voice' => l10n.notifDhikrVoice(n.p('host_name'), title),
        _ => n.params['complete'] == true ? l10n.notifDhikrAllDone(title) : l10n.notifDhikrDone(n.p('member'), title),
      },
    'reminder_event' => l10n.notifReminderEvent(title),
    'invitation' => switch (n.p('invitation')) {
        'surprise' => l10n.notifInvitationSurprise(n.p('host_name'), title),
        'cohost' => l10n.notifInvitationCohost(n.p('host_name'), title),
        'contest' => l10n.notifInvitationContest(n.p('host_name'), title),
        'guest' => l10n.notifInvitationGuest(n.p('host_name'), title),
        'dhikr' => l10n.notifInvitationDhikr(n.p('host_name'), title),
        'room' => l10n.notifInvitationRoom(n.p('host_name'), title),
        _ => l10n.notifInvitationStage(n.p('host_name'), title),
      },
    _ => title,
  };
}

String _prayerText(BuildContext context, AppNotification n) {
  final l10n = context.l10n;
  final prayer = groupPrayerName(context, n.p('title'));
  final when = prayerMoment(context, DateTime.tryParse(n.p('starts_at'))?.toLocal() ?? n.createdAt);
  return switch (n.p('step')) {
    'invited' => l10n.notifPrayerInvited(n.p('host_name'), prayer),
    'imam' => l10n.notifPrayerImam(n.p('host_name'), prayer),
    'moved' => l10n.notifPrayerMoved(prayer, when, n.p('place')),
    'soon' => l10n.notifPrayerSoon(prayer, when, n.p('place')),
    _ => l10n.notifPrayerCancelled(prayer),
  };
}

/// Where a notification leads, or null.
String? notificationTarget(AppNotification n) => switch (n.kind) {
      _ when n.p('khatm_id').isNotEmpty => Routes.khatmGroup(n.p('khatm_id')),
      _ when n.p('prayer_id').isNotEmpty => Routes.prayerMeeting(n.p('prayer_id')),
      'invitation' || 'reminder_event' when n.p('dhikr_id').isNotEmpty => Routes.dhikrCircle(n.p('dhikr_id')),
      'invitation' when n.p('room_id').isNotEmpty => Routes.connectRoom(n.p('room_id')),
      'live_followed' || 'reminder_recital' || 'invitation' when n.p('recital_id').isNotEmpty =>
        Routes.watchRecital(n.p('recital_id')),
      'clip_followed' when n.p('clip_id').isNotEmpty => Routes.watchClip(n.p('clip_id')),
      'reminder_event' when n.p('event_id').isNotEmpty => Routes.event(n.p('event_id')),
      _ => null,
    };

IconData _icon(AppNotification n) => switch (n.kind) {
      _ when n.p('khatm_id').isNotEmpty => Icons.menu_book,
      _ when n.p('prayer_id').isNotEmpty => Icons.mosque_outlined,
      'live_followed' => Icons.sensors,
      'clip_followed' => n.p('kind') == 'highlight' ? Icons.bookmark : Icons.play_circle_outline,
      'reminder_event' when n.p('dhikr_id').isNotEmpty => Icons.task_alt,
      'reminder_recital' || 'reminder_event' => Icons.alarm,
      'invitation' => switch (n.p('invitation')) {
          'surprise' => Icons.auto_awesome,
          'contest' => Icons.emoji_events_outlined,
          'guest' => Icons.podcasts,
          'room' || 'dhikr' => Icons.groups_outlined,
          _ => Icons.mic_none,
        },
      _ => Icons.notifications_none,
    };

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(notificationsProvider);
    final page = async.valueOrNull ?? NotificationPage.empty;
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.of(context).canPop() ? null : const HomeButton(),
        title: Text(l10n.notificationsTitle),
        actions: <Widget>[
          IconButton(
            key: const Key('notifications-settings'),
            tooltip: l10n.notifSettingsTitle,
            icon: const Icon(Icons.tune),
            onPressed: () => context.openPage(Routes.notificationSettings),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(notificationsProvider),
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: NafarSpacing.md),
          children: <Widget>[
            if (async.isLoading && page.items.isEmpty)
              const Padding(padding: EdgeInsets.all(NafarSpacing.xxl), child: Center(child: CircularProgressIndicator())),
            if (!async.isLoading && page.items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(NafarSpacing.xl),
                child: Text(l10n.notificationsEmpty,
                    key: const Key('notifications-empty'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: NafarColors.textMuted, height: 1.45)),
              ),
            if (page.unread > 0)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const Key('notifications-read-all'),
                  onPressed: () async {
                    await ref.read(notificationsRepositoryProvider).markAllRead();
                    ref.invalidate(notificationsProvider);
                  },
                  child: Text(l10n.notificationsReadAll),
                ),
              ),
            for (final n in page.items)
              ListTile(
                key: Key('notification-${n.id}'),
                leading: CircleAvatar(
                  backgroundColor: n.read ? NafarColors.surfaceAlt : NafarColors.primary,
                  foregroundColor: n.read ? NafarColors.textMuted : NafarBrand.gold,
                  child: Icon(_icon(n), size: 20),
                ),
                title: Text(notificationText(context, n),
                    style: TextStyle(fontWeight: n.read ? FontWeight.w500 : FontWeight.w800, height: 1.35)),
                subtitle: Text(Fmt.shortDateTime(context, n.createdAt.toLocal())),
                onTap: () async {
                  final to = notificationTarget(n);
                  if (to == null) return;
                  final code = n.p('invite_code');
                  if (n.p('invitation') == 'room' && code.isNotEmpty) {
                    // a private room: the invitation carries its code, joining takes one touch
                    try {
                      await ref.read(connectRepositoryProvider).joinByCode(code);
                    } on Object {
                      // already a member, or the code changed: the room says so
                    }
                  }
                  if (context.mounted) await context.openPage(to);
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// A bell with a gold dot when something is unread.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(notificationsProvider).valueOrNull?.unread ?? 0;
    return IconButton(
      key: const Key('notification-bell'),
      tooltip: context.l10n.notificationsTitle,
      onPressed: () => context.push(Routes.notifications),
      icon: Badge(
        isLabelVisible: unread > 0,
        backgroundColor: NafarBrand.gold,
        textColor: NafarBrand.navy,
        label: Text(unread > 9 ? '9+' : '$unread', key: const Key('notification-unread')),
        child: Icon(unread > 0 ? Icons.notifications : Icons.notifications_none, color: color),
      ),
    );
  }
}

class NotificationSettingsScreen extends ConsumerStatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  ConsumerState<NotificationSettingsScreen> createState() => _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends ConsumerState<NotificationSettingsScreen> {
  NotificationPrefs? _prefs;

  @override
  void initState() {
    super.initState();
    ref.read(notificationsRepositoryProvider).prefs().then((p) {
      if (mounted) setState(() => _prefs = p);
    }, onError: (Object _) {
      if (mounted) setState(() => _prefs = const NotificationPrefs());
    });
  }

  Future<void> _save(NotificationPrefs p) async {
    setState(() => _prefs = p);
    try {
      final saved = await ref.read(notificationsRepositoryProvider).savePrefs(p);
      if (mounted) setState(() => _prefs = saved);
    } on Object {
      // keep the switch where the person put it; it is sent again on the next change
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = _prefs;
    Widget sw(String key, String label, bool value, NotificationPrefs Function(bool) change) => SwitchListTile(
          key: Key('notif-pref-$key'),
          title: Text(label),
          value: value,
          onChanged: (v) => _save(change(v)),
        );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.notifSettingsTitle)),
      body: p == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(NafarSpacing.gutter),
                child: Text(l10n.notifSettingsHint, style: const TextStyle(color: NafarColors.textMuted, height: 1.4)),
              ),
              sw('lives', l10n.notifPrefLives, p.lives, (v) => p.copyWith(lives: v)),
              sw('clips', l10n.notifPrefClips, p.clips, (v) => p.copyWith(clips: v)),
              sw('reminders', l10n.notifPrefReminders, p.reminders, (v) => p.copyWith(reminders: v)),
              sw('invitations', l10n.notifPrefInvitations, p.invitations, (v) => p.copyWith(invitations: v)),
            ]),
    );
  }
}
