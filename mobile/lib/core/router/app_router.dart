import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/offline/presentation/downloads_screen.dart';
import '../../features/memorize/presentation/lesson_screen.dart';
import '../../features/memorize/presentation/memorize_screen.dart';
import '../../features/memorize/presentation/recite_screen.dart';
import '../../features/quran_progress/presentation/progress_screen.dart';
import '../../features/mushaf/presentation/mushaf_screen.dart';
import '../../features/mushaf/presentation/quran_book_screen.dart';
import '../../features/mushaf/presentation/surah_screen.dart';
import '../../features/academy/presentation/academy_screen.dart';
import '../../features/academy/presentation/course_screen.dart';
import '../../features/academy/presentation/enrollment_screen.dart';
import '../../features/auth/application/auth_controller.dart';
import '../../features/group_prayer/prayer_screens.dart';
import '../../features/khatm/khatm_screens.dart';
import '../../features/learn/presentation/assistant_screen.dart';
import '../../features/learn/presentation/dhikr.dart';
import '../../features/learn/presentation/guide_3d_screen.dart';
import '../../features/learn/presentation/learn_screen.dart';
import '../../features/learn/presentation/learn_topic_screen.dart';
import '../../features/learn/presentation/prayer_times_screen.dart';
import '../../features/learn/presentation/qibla_screen.dart';
import '../../features/learn/presentation/waxtaan_screen.dart';
import '../../features/auth/presentation/forgot_password_screen.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/auth/presentation/phone_sign_in_screen.dart';
import '../../features/auth/presentation/register_screen.dart';
import '../../features/connect/presentation/connect_screen.dart';
import '../../features/connect/presentation/room_live_screen.dart';
import '../../features/connect/presentation/room_screen.dart';
import '../../features/events/presentation/event_detail_screen.dart';
import '../../features/events/presentation/events_list_screen.dart';
import '../../features/home/presentation/home_shell.dart';
import '../../features/impact/presentation/daara_screen.dart';
import '../../features/impact/presentation/impact_screen.dart';
import '../../features/impact/presentation/my_daaras_screen.dart';
import '../../features/impact/presentation/need_screen.dart';
import '../../features/live/presentation/live_screen.dart';
import '../../features/my_applications/presentation/my_applications_screen.dart';
import '../../features/my_space/presentation/my_space_screen.dart';
import '../../features/scan/presentation/gate_screen.dart';
import '../../features/scan/presentation/gates_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/tours/presentation/tours_screen.dart';
import '../../features/tickets/presentation/ticket_detail_screen.dart';
import '../../features/tickets/presentation/tickets_screen.dart';
import '../../features/talents/presentation/apply_talent_screen.dart';
import '../../features/talents/data/tus_uploader.dart' show UploadSource;
import '../../features/talents/presentation/talents_screen.dart';
import '../../features/watch/presentation/talent_stage_screen.dart';
import '../../features/watch/presentation/create_contest_screen.dart';
import '../../features/watch/presentation/create_recital_screen.dart';
import '../../features/watch/presentation/creator_screen.dart';
import '../../features/watch/application/watch_controllers.dart';
import '../../features/watch/presentation/explore_screen.dart';
import '../../features/watch/presentation/feed_screen.dart';
import '../../features/watch/presentation/live_hub_screen.dart';
import '../../features/watch/presentation/post_clip_screen.dart';
import '../../features/watch/presentation/recital_screen.dart';
import '../../features/watch/presentation/regie_screen.dart';
import '../../features/watch/presentation/search_screen.dart';
import '../prefs/app_prefs.dart';
import '../../features/onboarding/interests_screen.dart';
import '../../features/onboarding/splash_screen.dart';
import '../../features/onboarding/welcome_screen.dart';
import '../../features/settings/presentation/account_screen.dart';
import '../../features/settings/presentation/privacy_screen.dart';
import '../widgets/page_missing.dart';
import 'invitation.dart';
import 'routes.dart';

export 'routes.dart';

/// Bridges Riverpod auth state to GoRouter's `refreshListenable`.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref<Object?> ref) {
    ref.listen<AsyncValue<bool>>(
      authControllerProvider,
      (_, __) => notifyListeners(),
    );
    ref.listen<AppPrefs>(appPrefsProvider, (_, __) => notifyListeners());
  }
}

/// Pure redirect logic (unit-testable).
String? authRedirect({
  required AsyncValue<bool> auth,
  required String location,
  bool welcomeSeen = true,
  bool interestsDone = true,
}) {
  if (location == Routes.privacy) return null; // open to everyone, signed in or not
  final isPublic = Routes.public.contains(location);
  if (auth.isLoading && !auth.hasValue) {
    return location == Routes.splash ? null : Routes.splash;
  }
  final loggedIn = auth.valueOrNull ?? false;
  if (!loggedIn) {
    if (isPublic) return null;
    return welcomeSeen ? Routes.login : Routes.welcome;
  }
  if (isPublic || location == Routes.splash) return interestsDone ? Routes.home : Routes.interests;
  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);
  final rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');

  final router = GoRouter(
    navigatorKey: rootKey,
    initialLocation: Routes.home,
    refreshListenable: refresh,
    debugLogDiagnostics: false,
    redirect: (context, state) {
      final at = state.matchedLocation;
      final to = authRedirect(
        auth: ref.read(authControllerProvider),
        location: at,
        welcomeSeen: ref.read(appPrefsProvider).welcomeSeen,
        interestsDone: ref.read(appPrefsProvider).interestsDone,
      );
      return withInvitation(at: at, to: to);
    },
    errorBuilder: (_, __) => const PageMissingScreen(),
    routes: <RouteBase>[
      GoRoute(
        path: Routes.privacy,
        builder: (_, __) => const PrivacyScreen(),
      ),
      GoRoute(
        path: Routes.splash,
        builder: (_, __) => const SplashScreen(),
      ),
      GoRoute(
        path: Routes.welcome,
        pageBuilder: (_, __) => const NoTransitionPage<void>(child: WelcomeScreen()),
      ),
      GoRoute(
        path: Routes.interests,
        builder: (_, __) => const InterestsScreen(),
      ),
      GoRoute(
        path: Routes.login,
        builder: (_, __) => const PhoneSignInScreen(),
        routes: <RouteBase>[
          // Routes.passwordLogin ("Autres options").
          GoRoute(
            path: 'password',
            builder: (_, __) => const PasswordLoginScreen(),
          ),
          GoRoute(
            path: 'forgot',
            builder: (_, state) => ForgotPasswordScreen(
              identifier: state.extra is String ? state.extra! as String : '',
            ),
          ),
        ],
      ),
      GoRoute(
        path: Routes.register,
        builder: (_, __) => const RegisterScreen(),
      ),
      GoRoute(
        path: Routes.notifications,
        parentNavigatorKey: rootKey,
        builder: (_, __) => const NotificationsScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => HomeShell(navigationShell: shell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: Routes.feed,
                builder: (_, __) => const FeedScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: 'post',
                    parentNavigatorKey: rootKey,
                    builder: (_, state) => PostClipScreen(
                        initial: state.extra is UploadSource ? state.extra! as UploadSource : null),
                  ),
                  GoRoute(
                    path: 'explore',
                    parentNavigatorKey: rootKey,
                    builder: (_, __) => const ExploreScreen(),
                  ),
                  GoRoute(
                    path: 'talents',
                    parentNavigatorKey: rootKey,
                    builder: (_, __) => const TalentStageScreen(),
                  ),
                  GoRoute(
                    path: 'search',
                    parentNavigatorKey: rootKey,
                    builder: (_, state) => SearchScreen(initial: state.uri.queryParameters['q'] ?? ''),
                  ),
                  GoRoute(
                    path: 'tours',
                    parentNavigatorKey: rootKey,
                    builder: (_, __) => const ToursScreen(),
                  ),
                  GoRoute(
                    path: 'clips/:clipId',
                    parentNavigatorKey: rootKey,
                    builder: (_, state) =>
                        ClipsPlayer(source: singleClipFeedProvider(state.pathParameters['clipId']!)),
                  ),
                  GoRoute(
                    path: 'collections/:collectionId',
                    parentNavigatorKey: rootKey,
                    builder: (_, state) => ClipsPlayer(
                      source: collectionFeedProvider(state.pathParameters['collectionId']!),
                      initial: int.tryParse(state.uri.queryParameters['start'] ?? '') ?? 0,
                    ),
                  ),
                  GoRoute(
                    path: 'creators/:userId',
                    parentNavigatorKey: rootKey,
                    builder: (_, state) =>
                        CreatorScreen(userId: state.pathParameters['userId']!),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: Routes.live,
                builder: (_, __) => const LiveHubScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: 'stage',
                    parentNavigatorKey: rootKey, // full-screen
                    builder: (_, __) => const LiveScreen(),
                  ),
                  GoRoute(
                    path: 'new',
                    parentNavigatorKey: rootKey,
                    builder: (_, __) => const CreateRecitalScreen(),
                  ),
                  GoRoute(
                    path: 'contest',
                    parentNavigatorKey: rootKey,
                    builder: (_, __) => const CreateContestScreen(),
                  ),
                  GoRoute(
                    path: 'r/:recitalId',
                    parentNavigatorKey: rootKey, // full-screen
                    builder: (_, state) =>
                        RecitalScreen(recitalId: state.pathParameters['recitalId']!),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'regie',
                        parentNavigatorKey: rootKey,
                        builder: (_, state) =>
                            RegieScreen(recitalId: state.pathParameters['recitalId']!),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: Routes.events,
                builder: (_, __) => const EventsListScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: ':id',
                    builder: (_, state) =>
                        EventDetailScreen(eventId: state.pathParameters['id']!),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'live',
                        parentNavigatorKey:
                            rootKey, // full-screen, no bottom bar
                        builder: (_, state) =>
                            LiveScreen(eventId: state.pathParameters['id']),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: Routes.discover,
                builder: (_, __) => const ConnectScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: 'rooms/:roomId',
                    builder: (_, state) =>
                        RoomScreen(roomId: state.pathParameters['roomId']!),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'lives/:liveId',
                        parentNavigatorKey: rootKey, // full-screen
                        builder: (_, state) => RoomLiveScreen(
                            liveId: state.pathParameters['liveId']!),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: Routes.quran,
                builder: (_, __) => const AcademyScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: 'read',
                    builder: (_, __) => const MushafScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: ':surah',
                        builder: (_, state) => SurahScreen(
                          surah: _surahOf(state),
                          riwaya: state.uri.queryParameters['riwaya'] == 'warsh' ? 'warsh' : 'hafs',
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'book',
                    builder: (_, state) =>
                        QuranBookScreen(initialPage: int.tryParse(state.uri.queryParameters['page'] ?? '')),
                  ),
                  GoRoute(
                    path: 'memorize',
                    builder: (_, __) => const MemorizeScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: ':surah',
                        builder: (_, state) => LessonScreen(
                          surah: _surahOf(state),
                          first: int.tryParse(state.uri.queryParameters['first'] ?? ''),
                          last: int.tryParse(state.uri.queryParameters['last'] ?? ''),
                        ),
                        routes: <RouteBase>[
                          GoRoute(
                            path: 'recite',
                            parentNavigatorKey: rootKey, // full-screen
                            builder: (_, state) => ReciteScreen(
                              surah: _surahOf(state),
                              first: int.tryParse(state.uri.queryParameters['first'] ?? '') ?? 1,
                              last: int.tryParse(state.uri.queryParameters['last'] ?? '') ?? 1,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  GoRoute(path: 'progress', builder: (_, __) => const ProgressScreen()),
                  GoRoute(path: 'offline', builder: (_, __) => const DownloadsScreen()),
                  GoRoute(
                    path: 'islam',
                    builder: (_, __) => const LearnScreen(),
                    routes: <RouteBase>[
                      GoRoute(path: 'times', builder: (_, __) => const PrayerTimesScreen()),
                      GoRoute(
                          path: 'qibla', parentNavigatorKey: rootKey, builder: (_, __) => const QiblaScreen()),
                      GoRoute(
                        path: 'dhikr',
                        parentNavigatorKey: rootKey, // the beads need the whole screen
                        builder: (_, __) => const DhikrScreen(),
                        routes: <RouteBase>[
                          GoRoute(
                            path: ':circleId',
                            parentNavigatorKey: rootKey,
                            // Keyed: a notification may open another group from this page.
                            builder: (_, state) => DhikrCircleScreen(
                              state.pathParameters['circleId']!,
                              key: ValueKey<String>(state.pathParameters['circleId']!),
                            ),
                          ),
                        ],
                      ),
                      GoRoute(
                        path: 'khatm',
                        parentNavigatorKey: rootKey,
                        builder: (_, __) => const KhatmHome(),
                        routes: <RouteBase>[
                          GoRoute(
                            path: ':groupId',
                            parentNavigatorKey: rootKey,
                            builder: (_, state) => KhatmScreen(state.pathParameters['groupId']!),
                          ),
                        ],
                      ),
                      GoRoute(
                        path: 'prayers',
                        parentNavigatorKey: rootKey,
                        builder: (_, __) => const PrayersHome(),
                        routes: <RouteBase>[
                          GoRoute(
                            path: ':meetingId',
                            parentNavigatorKey: rootKey,
                            builder: (_, state) => PrayerMeetingScreen(state.pathParameters['meetingId']!),
                          ),
                        ],
                      ),
                      GoRoute(path: 'waxtaan', builder: (_, __) => const WaxtaanScreen()),
                      GoRoute(path: 'ask', builder: (_, __) => const AssistantScreen()),
                      GoRoute(
                        path: 'guide/:topic',
                        builder: (_, state) => LearnTopicScreen(topicId: state.pathParameters['topic']!),
                        routes: <RouteBase>[
                          GoRoute(
                            path: '3d',
                            parentNavigatorKey: rootKey, // full-screen
                            builder: (_, state) => Guide3dScreen(topicId: state.pathParameters['topic']!),
                          ),
                        ],
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'courses/:courseId',
                    builder: (_, state) => CourseScreen(
                        courseId: state.pathParameters['courseId']!),
                  ),
                  GoRoute(
                    path: 'learning/:enrollmentId',
                    builder: (_, state) => EnrollmentScreen(
                        enrollmentId: state.pathParameters['enrollmentId']!),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: Routes.mySpace,
                builder: (_, __) => const MySpaceScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: 'applications',
                    builder: (_, __) => const MyApplicationsScreen(),
                  ),
                  GoRoute(
                    path: 'tickets',
                    builder: (_, __) => const TicketsScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: ':ticketId',
                        builder: (_, state) => TicketDetailScreen(
                          ticketId: state.pathParameters['ticketId']!,
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'settings',
                    builder: (_, __) => const SettingsScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'account',
                        builder: (_, __) => const AccountScreen(),
                        routes: <RouteBase>[
                          GoRoute(path: 'blocked', builder: (_, __) => const BlockedScreen()),
                        ],
                      ),
                      GoRoute(
                        path: 'notifications',
                        builder: (_, __) => const NotificationSettingsScreen(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'talents',
                    builder: (_, __) => const TalentsScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'apply',
                        builder: (_, __) => const ApplyTalentScreen(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'impact',
                    builder: (_, __) => const ImpactScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'mine',
                        builder: (_, __) => const MyDaarasScreen(),
                      ),
                      GoRoute(
                        path: 'needs/:needId',
                        builder: (_, state) => NeedScreen(
                          needId: state.pathParameters['needId']!,
                        ),
                      ),
                      GoRoute(
                        path: 'daaras/:daaraId',
                        builder: (_, state) => DaaraScreen(
                          daaraId: state.pathParameters['daaraId']!,
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'gates',
                    builder: (_, __) => const GatesScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: ':eventVenueId',
                        builder: (_, state) => GateScreen(
                          eventVenueId: state.pathParameters['eventVenueId']!,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

int _surahOf(GoRouterState state) => (int.tryParse(state.pathParameters['surah'] ?? '') ?? 1).clamp(1, 114);
