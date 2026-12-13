import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_client.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/api/idempotency.dart';
import 'package:nafar/core/l10n/formatters.dart';
import 'package:nafar/core/models/application.dart';
import 'package:nafar/core/models/event.dart';
import 'package:nafar/core/models/ticket.dart';
import 'package:nafar/core/models/user.dart';
import 'package:nafar/core/router/app_router.dart';
import 'package:nafar/features/auth/data/auth_repository.dart';
import 'package:nafar/features/auth/domain/countries.dart';
import 'package:nafar/features/auth/domain/phone.dart';

import 'helpers.dart';

/// Answers every request with a fixed status and JSON body.
class _FixedAdapter implements HttpClientAdapter {
  _FixedAdapter(this.status, this.body);

  final int status;
  final Object body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      );

  @override
  void close({bool force = false}) {}
}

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

    test('phone and password sign-in pages are public', () {
      for (final path in <String>[
        Routes.login,
        Routes.passwordLogin,
        Routes.register,
      ]) {
        expect(
          authRedirect(auth: const AsyncData<bool>(false), location: path),
          isNull,
        );
        expect(
          authRedirect(auth: const AsyncData<bool>(true), location: path),
          Routes.events,
        );
      }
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

  group('phone normalization (E.164)', () {
    test('Senegal default prefix', () {
      expect(normalizePhone('+221', '77 123 45 67'), '+221771234567');
      expect(normalizePhone('+221', '771234567'), '+221771234567');
      expect(normalizePhone('221', '77-123-45-67'), '+221771234567');
      expect(normalizePhone('+221', '33 823 45 67'), '+221338234567');
    });

    test('number typed with its own international prefix', () {
      expect(normalizePhone('+221', '+221 77 123 45 67'), '+221771234567');
      expect(normalizePhone('+221', '00221771234567'), '+221771234567');
      expect(normalizePhone('+221', '+33 6 12 34 56 78'), '+33612345678');
    });

    test('country code not repeated, trunk 0 dropped', () {
      expect(normalizePhone('+221', '221771234567'), '+221771234567');
      expect(normalizePhone('+33', '06 12 34 56 78'), '+33612345678');
      expect(normalizePhone('+223', '(76) 12.34.56'), '+22376123456');
    });

    test('Canada and the US (+1), and other countries', () {
      expect(normalizePhone('+1', '(514) 555-0123'), '+15145550123');
      expect(normalizePhone('+1', '1 514 555 0123'), '+15145550123');
      expect(normalizePhone('+221', '+1 438 555 0199'), '+14385550199');
      expect(normalizePhone('+1', '514 555 012'), isNull); // 9 digits
      expect(normalizePhone('+1', '1514555012'), isNull); // area code 151
      expect(normalizePhone('+1', '514 155 0123'), isNull); // exchange 155
      expect(normalizePhone('+39', '312 345 6789'), '+393123456789');
      expect(normalizePhone('+7', '912 345 67 89'), '+79123456789');
    });

    test('country list: flags and dial codes', () {
      expect(phoneCountries.first.dialCode, '+221');
      expect(countryForDialCode('+1')!.iso, 'CA');
      expect(const Country('SN', '+221', 'Sénégal').flag, '🇸🇳');
      for (final c in phoneCountries) {
        expect(normalizeCountryCode(c.dialCode), isNotNull, reason: c.iso);
      }
    });

    test('rejects invalid input', () {
      expect(normalizePhone('+221', ''), isNull);
      expect(normalizePhone('+221', '7712'), isNull); // too short for Senegal
      expect(normalizePhone('+221', '7712345678'), isNull); // 10 digits
      expect(normalizePhone('+221', '77abc4567'), isNull);
      expect(normalizePhone('abc', '771234567'), isNull);
      expect(normalizePhone('+1', '123'), isNull);
    });

    test('country code and OTP helpers', () {
      expect(normalizeCountryCode('+221'), '221');
      expect(normalizeCountryCode('00221'), '221');
      expect(normalizeCountryCode('+0'), isNull);
      expect(normalizeCountryCode('+2210'), isNull);
      expect(formatPhoneForDisplay('+221771234567'), '+221 77 123 45 67');
      expect(formatPhoneForDisplay('+33612345678'), '+33612345678');
      expect(isValidOtpCode('123456'), isTrue);
      expect(isValidOtpCode('12345'), isFalse);
      expect(isValidOtpCode('12345a'), isFalse);
    });
  });

  group('OTP auth contract', () {
    test('OtpVerifyRequest omits an empty full_name', () {
      const req = OtpVerifyRequest(phone: '+221771234567', code: '123456');
      expect(req.toJson(), <String, dynamic>{
        'phone': '+221771234567',
        'code': '123456',
        'preferred_language': 'fr',
      });
      const signUp = OtpVerifyRequest(
        phone: '+221771234567',
        code: '123456',
        fullName: '  Awa Ndiaye ',
        preferredLanguage: 'wo',
      );
      expect(signUp.toJson()['full_name'], 'Awa Ndiaye');
      expect(signUp.toJson()['preferred_language'], 'wo');
    });

    test('OtpChallenge parses the simulated code', () {
      final c = OtpChallenge.fromJson(<String, dynamic>{
        'expires_at': '2030-01-01T10:00:00Z',
        'simulated': true,
        'simulated_code': '042195',
      });
      expect(c.simulated, isTrue);
      expect(c.simulatedCode, '042195');
      expect(c.expiresAt, isNotNull);
    });

    test('Me exposes phone_verified_at', () {
      final me = Me.fromJson(<String, dynamic>{
        'id': 'u1',
        'full_name': 'Awa',
        'phone': '+221771234567',
        'phone_verified_at': '2030-01-01T10:00:00Z',
        'email': null,
        'preferred_language': 'wo',
        'roles': <Object>[],
      });
      expect(me.phoneVerifiedAt, isNotNull);
      expect(me.isPhoneVerified, isTrue);
    });

    test('429 codes are rate limits', () {
      final e = ApiException.fromResponse(429, <String, dynamic>{
        'detail': <String, dynamic>{
          'code': 'otp_rate_limited',
          'message': 'Too many codes',
        },
      });
      expect(e.isRateLimited, isTrue);
      expect(
        ApiException.fromResponse(422, <String, dynamic>{
          'detail': <String, dynamic>{'code': 'full_name_required'},
        }).isRateLimited,
        isFalse,
      );
    });

    test('401 invalid_token always signs out; wrong credentials do not', () {
      final invalidToken = <String, dynamic>{
        'detail': <String, dynamic>{
          'code': 'invalid_token',
          'message': 'Invalid or expired token',
        },
      };
      expect(
        ApiException.shouldSignOut(
          statusCode: 401,
          data: invalidToken,
          path: '/me',
        ),
        isTrue,
      );
      expect(
        ApiException.shouldSignOut(
          statusCode: 401,
          data: invalidToken,
          path: '/auth/logout',
        ),
        isTrue,
      );
      expect(
        ApiException.shouldSignOut(
          statusCode: 401,
          data: <String, dynamic>{
            'detail': <String, dynamic>{'code': 'invalid_credentials'},
          },
          path: '/auth/login',
        ),
        isFalse,
      );
      expect(
        ApiException.shouldSignOut(statusCode: 401, data: null, path: '/me'),
        isTrue,
      );
      expect(
        ApiException.shouldSignOut(statusCode: 403, data: null, path: '/me'),
        isFalse,
      );
    });
  });

  group('AuthInterceptor', () {
    Future<int> unauthorizedCalls(int status, Object body, String path) async {
      var calls = 0;
      final dio = buildDio(
        store: InMemorySecureStore(),
        onUnauthorized: () => calls++,
        baseUrl: 'http://test.invalid',
      )..httpClientAdapter = _FixedAdapter(status, body);
      try {
        await dio.get<Object?>(path);
      } on DioException {
        // expected
      }
      return calls;
    }

    test('401 invalid_token signs out, even under /auth/', () async {
      final body = <String, dynamic>{
        'detail': <String, dynamic>{'code': 'invalid_token', 'message': 'x'},
      };
      expect(await unauthorizedCalls(401, body, '/me'), 1);
      expect(await unauthorizedCalls(401, body, '/auth/logout'), 1);
    });

    test('wrong password and 429 do not sign out', () async {
      expect(
        await unauthorizedCalls(
          401,
          <String, dynamic>{
            'detail': <String, dynamic>{'code': 'invalid_credentials'},
          },
          '/auth/login',
        ),
        0,
      );
      expect(
        await unauthorizedCalls(
          429,
          <String, dynamic>{
            'detail': <String, dynamic>{'code': 'rate_limited'},
          },
          '/auth/login',
        ),
        0,
      );
    });
  });
}
