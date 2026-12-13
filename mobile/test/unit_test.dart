import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_client.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/api/idempotency.dart';
import 'package:nafar/core/l10n/formatters.dart';
import 'package:nafar/core/models/application.dart';
import 'package:nafar/core/models/event.dart';
import 'package:nafar/core/models/ticket.dart';
import 'package:nafar/core/router/app_router.dart';

void main() {
  group('IdempotencyKeys', () {
    test('generates unique UUID v4 values', () {
      final uuidV4 = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      final keys = List<String>.generate(50, (_) => IdempotencyKeys.generate());
      expect(keys.every(uuidV4.hasMatch), isTrue);
      expect(keys.toSet().length, keys.length);
    });

    test('idempotentOptions sets the header', () {
      final opts = idempotentOptions('k-123');
      expect(opts.headers?['Idempotency-Key'], 'k-123');
    });
  });

  group('models', () {
    test('Application parses status, waitlist and deadline', () {
      final a = Application.fromJson(<String, dynamic>{
        'id': 'a1',
        'event_id': 'e1',
        'event_venue_id': null,
        'mode': 'remote',
        'party_size': 3,
        'status': 'waitlisted',
        'waitlist_position': 12,
        'confirm_deadline': '2030-01-01T10:00:00Z',
      });
      expect(a.status, ApplicationStatus.waitlisted);
      expect(a.mode, ParticipationMode.remote);
      expect(a.waitlistPosition, 12);
      expect(a.confirmDeadline, isNotNull);
      expect(ApplicationStatus.parse('bogus'), ApplicationStatus.unknown);
    });

    test('ApplicationRequest sends ONLY the mode for remote', () {
      const req = ApplicationRequest(
        mode: ParticipationMode.remote,
        partySize: 3,
        eventVenueId: 'ev1',
        categoryCode: 'general',
        accessibilityNeeds: 'wheelchair',
      );
      expect(req.toJson(), <String, dynamic>{'mode': 'remote'});
    });

    test('ApplicationRequest physical omits empty category/needs', () {
      const req = ApplicationRequest(
        mode: ParticipationMode.physical,
        partySize: 4,
        eventVenueId: 'ev1',
        accessibilityNeeds: '  ',
      );
      expect(req.toJson(), <String, dynamic>{
        'mode': 'physical',
        'event_venue_id': 'ev1',
        'party_size': 4,
      });
    });

    test('ApiException parses {detail: {code, message}}', () {
      final e = ApiException.fromResponse(409, <String, dynamic>{
        'detail': <String, dynamic>{
          'code': 'already_applied',
          'message': 'You already have an application for this event',
        },
      });
      expect(e.code, 'already_applied');
      expect(e.isConflict, isTrue);
      expect(e.message, startsWith('You already'));
    });

    test('ApiException parses FastAPI 422 validation lists', () {
      final e = ApiException.fromResponse(422, <String, dynamic>{
        'detail': <Map<String, dynamic>>[
          <String, dynamic>{
            'loc': <String>['body', 'party_size'],
            'msg': 'Input should be greater than 0',
            'type': 'greater_than',
          },
        ],
      });
      expect(e.isValidation, isTrue);
      expect(e.message, 'party_size: Input should be greater than 0');
    });

    test('Ticket survives the offline cache round-trip', () {
      const t = Ticket(
        id: 't1',
        applicationId: 'a1',
        seatIndex: 2,
        qrPayload: 'NAFAR-DEMO-PAYLOAD',
        status: TicketStatus.valid,
        eventId: 'e1',
      );
      final back = Ticket.fromJson(t.toJson());
      expect(back.qrPayload, t.qrPayload);
      expect(back.status, TicketStatus.valid);
      expect(back.seatIndex, 2);
    });

    test('Event parses nested venues and categories', () {
      final e = NafarEvent.fromJson(<String, dynamic>{
        'id': 'e1',
        'title': 'Veillée fictive',
        'starts_at': '2030-03-01T20:00:00Z',
        'status': 'registration_open',
        'max_party_size': 4,
        'confirmation_window_hours': 48,
        'venues': <Map<String, dynamic>>[
          <String, dynamic>{
            'event_venue_id': 'ev1',
            'venue': <String, dynamic>{
              'id': 'v1',
              'name': 'Centre A',
              'kind': 'community_center',
              'city': 'Thiès',
              'region': 'Thiès',
              'country': 'SN',
              'latitude': null,
              'longitude': null,
              'max_capacity': 800,
              'accessibility_info': null,
              'status': 'approved',
            },
            'approved_capacity': 500,
            'capacity_status': 'proposed',
            'held_seats': 20,
            'categories': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'c1',
                'code': 'general',
                'name': 'Grand public',
                'quota_seats': 450,
                'held_seats': 0,
                'priority': 100,
              },
            ],
          },
        ],
      });
      expect(e.isRegistrationOpen, isTrue);
      expect(e.venues.single.approvedCapacity, 500);
      expect(e.venues.single.categories.single.code, 'general');
      expect(e.venues.single.capacityStatus, CapacityStatus.proposed);
      expect(e.venues.single.venue.isCommunityCenter, isTrue);
      expect(e.venues.single.venue.maxCapacity, 800);
      expect(e.bookableVenues, isEmpty);
      expect(e.remoteParticipationEnabled, isTrue);
    });
  });

  group('router', () {
    test('unauthenticated users are sent to login', () {
      expect(
        authRedirect(auth: const AsyncData<bool>(false), location: '/events'),
        '/login',
      );
      expect(
        authRedirect(auth: const AsyncData<bool>(false), location: '/register'),
        isNull,
      );
    });

    test('authenticated users skip login', () {
      expect(
        authRedirect(auth: const AsyncData<bool>(true), location: '/login'),
        '/events',
      );
      expect(
        authRedirect(
          auth: const AsyncData<bool>(true),
          location: Routes.tickets,
        ),
        isNull,
      );
    });

    test('loading state shows splash', () {
      expect(
        authRedirect(auth: const AsyncLoading<bool>(), location: '/events'),
        '/splash',
      );
    });
  });

  test('splitDuration never goes negative', () {
    final p = splitDuration(
      const Duration(days: 1, hours: 2, minutes: 3, seconds: 4),
    );
    expect((p.days, p.hours, p.minutes, p.seconds), (1, 2, 3, 4));
    final n = splitDuration(const Duration(seconds: -10));
    expect(n.days + n.hours + n.minutes + n.seconds, 0);
  });
}
