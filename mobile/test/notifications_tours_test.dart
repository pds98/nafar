import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/notifications.dart';
import 'package:nafar/core/models/tours.dart';
import 'package:nafar/features/notifications/data/notifications_repository.dart';
import 'package:nafar/features/notifications/presentation/notifications_screen.dart';
import 'package:nafar/features/notifications/presentation/remind_button.dart';
import 'package:nafar/features/tours/data/tours_repository.dart';
import 'package:nafar/features/tours/presentation/tours_screen.dart';

import 'helpers.dart';

// All data below is fictional.
class FakeNotifications extends NotificationsRepository {
  FakeNotifications() : super(Dio());

  final calls = <String>[];
  NotificationPrefs prefsValue = const NotificationPrefs();

  @override
  Future<NotificationPage> page() async => NotificationPage.fromJson(<String, dynamic>{
        'unread': 2,
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'n1',
            'kind': 'invitation',
            'params': <String, dynamic>{
              'recital_id': 'r1',
              'title': 'Nuit (démo)',
              'host_name': 'Awa Démo',
              'invitation': 'surprise'
            },
            'read': false,
            'created_at': '2026-12-20T10:00:00Z',
          },
          <String, dynamic>{
            'id': 'n2',
            'kind': 'clip_followed',
            'params': <String, dynamic>{
              'clip_id': 'c1',
              'title': 'Al-Mulk (démo)',
              'author_name': 'Moussa Démo',
              'kind': 'highlight'
            },
            'read': false,
            'created_at': '2026-12-20T09:00:00Z',
          },
        ],
      });

  @override
  Future<void> markAllRead() async => calls.add('read-all');

  @override
  Future<NotificationPrefs> prefs() async => prefsValue;

  @override
  Future<NotificationPrefs> savePrefs(NotificationPrefs p) async {
    calls.add('prefs:${p.toJson()}');
    return prefsValue = p;
  }

  @override
  Future<Set<String>> reminders() async => <String>{};

  @override
  Future<void> setReminder(String kind, String id, {required bool on}) async => calls.add('remind:$kind:$id:$on');
}

class FakeTours extends ToursRepository {
  FakeTours() : super(Dio());

  @override
  Future<List<Tour>> tours() async => <Tour>[
        Tour.fromJson(<String, dynamic>{
          'id': 't1',
          'title': 'Tournée des daaras (démo)',
          'description': '',
          'stops': <Map<String, dynamic>>[
            _stop('s1', 1, 'Saint-Louis', 16.03, -16.49, talents: <Map<String, dynamic>>[
              <String, dynamic>{'user_id': 'u2', 'display_name': 'Aïssatou Démo', 'region': 'Saint-Louis'},
            ]),
            _stop('s2', 2, 'Touba', 14.85, -15.88),
            _stop('s3', 3, 'Paris', 48.85, 2.35),
          ],
        }),
      ];
}

Map<String, dynamic> _stop(String id, int pos, String city, double lat, double lng,
        {List<Map<String, dynamic>> talents = const <Map<String, dynamic>>[]}) =>
    <String, dynamic>{
      'id': id,
      'position': pos,
      'city': city,
      'region': city,
      'country': 'SN',
      'latitude': lat,
      'longitude': lng,
      'visited_on': '2026-11-0$pos',
      'summary': 'Étape fictive à $city.',
      'talents_found': 4,
      'talents': talents,
    };

Future<void> _pump(WidgetTester tester, Widget child, FakeNotifications n) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(child, overrides: <Override>[
    notificationsRepositoryProvider.overrideWithValue(n),
    toursRepositoryProvider.overrideWithValue(FakeTours()),
  ]));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the bell lists invitations and new videos in the reader\'s words', (tester) async {
    final n = FakeNotifications();
    await _pump(tester, const NotificationsScreen(), n);
    expect(find.text('Surprise ! Awa Démo vous invite sur scène : Nuit (démo)'), findsOneWidget);
    expect(find.text('Un moment fort de Moussa Démo : Al-Mulk (démo)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notifications-read-all')));
    await tester.pumpAndSettle();
    expect(n.calls, contains('read-all'));
  });

  testWidgets('the bell shows the unread count', (tester) async {
    await _pump(tester, const Scaffold(body: NotificationBell()), FakeNotifications());
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('choose what to hear about', (tester) async {
    final n = FakeNotifications();
    await _pump(tester, const NotificationSettingsScreen(), n);
    await tester.tap(find.byKey(const Key('notif-pref-lives')));
    await tester.pumpAndSettle();
    expect(n.calls.single, contains('lives: false'));
  });

  testWidgets('remind me toggles a reminder', (tester) async {
    final n = FakeNotifications();
    await _pump(tester, const Scaffold(body: Center(child: RemindButton(kind: 'event', id: 'e1'))), n);
    expect(find.text('Me rappeler'), findsOneWidget);
    await tester.tap(find.byKey(const Key('remind-event')));
    await tester.pumpAndSettle();
    expect(n.calls, contains('remind:event:e1:true'));
    expect(find.text('Rappel mis'), findsOneWidget);
  });

  testWidgets('tours: map of Senegal, stops, named verified talents, abroad apart', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _pump(tester, const ToursScreen(), FakeNotifications());
    expect(find.byKey(const Key('tour-map')), findsOneWidget);
    expect(find.text('Ailleurs dans le monde'), findsOneWidget);
    expect(find.text('12 voix entendues'), findsOneWidget);
    // the last stop visited on the map is shown first
    expect(find.text('2. Touba'), findsWidgets);
    await tester.tap(find.byKey(const Key('tour-stop-s1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tour-talent-u2')), findsOneWidget);
    expect(find.text("Les voix d'enfants ne sont jamais nommées."), findsOneWidget);
  });
}
