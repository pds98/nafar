import 'json.dart';

/// `RoleOut` (backend/openapi.json): a role, optionally scoped
/// (`scope_type` ∈ platform|region|event|venue|school|family|competition).
class RoleAssignment {
  const RoleAssignment({
    required this.role,
    this.scopeType = 'platform',
    this.scopeId,
  });

  factory RoleAssignment.fromJson(Json j) => RoleAssignment(
        role: jString(j, 'role'),
        scopeType: jString(j, 'scope_type', 'platform'),
        scopeId: jStringOrNull(j, 'scope_id'),
      );

  final String role;
  final String scopeType;
  final String? scopeId;
}

/// `UserOut`.
class Me {
  const Me({
    required this.id,
    required this.fullName,
    required this.roles,
    this.phone,
    this.email,
    this.preferredLanguage = 'fr',
  });

  factory Me.fromJson(Json j) => Me(
        id: jString(j, 'id'),
        fullName: jString(j, 'full_name'),
        phone: jStringOrNull(j, 'phone'),
        email: jStringOrNull(j, 'email'),
        preferredLanguage: jString(j, 'preferred_language', 'fr'),
        roles: jList(j, 'roles').map(RoleAssignment.fromJson).toList(),
      );

  final String id;
  final String fullName;
  final String? phone;
  final String? email;
  final String preferredLanguage;
  final List<RoleAssignment> roles;

  bool hasRole(String role) => roles.any((r) => r.role == role);

  /// Staff allowed to scan tickets at a venue.
  bool get isEventStaff =>
      hasRole('event_staff') ||
      hasRole('venue_manager') ||
      hasRole('platform_admin');
}
