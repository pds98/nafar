import 'routes.dart';

/// The link of a group opened before signing in. Someone who only wants to join is taken there once
/// signed in, not to the home page.
///
/// It lives outside the router, which is made anew when an account opens (so an old router may
/// still ask for it), and is forgotten only once the group has really been shown.
String? pendingInvitation;

bool isGroupInvitation(String location) =>
    <String>[Routes.khatm, Routes.prayers, Routes.dhikr].any((r) => location.startsWith('$r/') && location.length > r.length + 1);

/// Where to go instead of [to], the destination chosen by the sign-in rules (null: stay [at]).
String? withInvitation({required String at, required String? to}) {
  if (to != null && isGroupInvitation(at)) pendingInvitation = at;
  final landing = to ?? at;
  final link = pendingInvitation;
  return link != null && (landing == Routes.home || landing == Routes.interests) ? link : to;
}
