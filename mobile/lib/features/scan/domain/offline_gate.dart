import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Offline entrance control, with no secret on the device.
///
/// Tickets (`NAFAR2.<ticket>.<venue>.<signature>`) and the staff list are
/// signed with NAFAR's Ed25519 key; the device only holds the public key
/// (`GET /tickets/signing-key`). SMS backup codes are checked against a slow
/// salted hash (PBKDF2), so a lost phone does not reveal the codes.
///
/// Same rules as the server reference (backend/tests/offline_gate.py): each
/// device only knows its own entries, so a ticket admitted at two gates while
/// offline is accepted twice here and flagged by the server at sync. Exits are
/// always let through (the person may have come in at another gate).
///
/// Legacy `NAFAR1` tickets are not checked here: since v2 the app shows every
/// holder a `NAFAR2` code, and the server still accepts `NAFAR1` online.
class OfflineGate {
  OfflineGate._({
    required this.eventVenueId,
    required this.generatedAt,
    required Set<String> valid,
    required Map<String, List<String>> codes,
    required this.codeIterations,
    required SimplePublicKey publicKey,
    Set<String>? inside,
  })  : _valid = valid,
        _codes = codes,
        _publicKey = publicKey,
        inside = inside ?? <String>{};

  final String eventVenueId;
  final DateTime? generatedAt;
  final int codeIterations;
  final Set<String> _valid;
  final Map<String, List<String>> _codes;
  final SimplePublicKey _publicKey;

  /// Tickets this device has let in (and not out).
  final Set<String> inside;

  int get ticketCount => _valid.length;

  static final _ed25519 = Ed25519();

  /// Verifies the staff list with the public key; throws [GateListError] when
  /// it was not signed by NAFAR or is not for a known format.
  static Future<OfflineGate> open({
    required String publicKeyB64u,
    required String payload,
    required String signatureB64u,
    Set<String>? inside,
  }) async {
    final SimplePublicKey publicKey;
    final bool ok;
    try {
      publicKey = SimplePublicKey(
        unb64u(publicKeyB64u),
        type: KeyPairType.ed25519,
      );
      ok = await _ed25519.verify(
        utf8.encode(payload),
        signature: Signature(unb64u(signatureB64u), publicKey: publicKey),
      );
    } on Object {
      throw const GateListError('signature');
    }
    if (!ok) throw const GateListError('signature');
    try {
      return _parse(payload, publicKey, inside);
    } on GateListError {
      rethrow;
    } on Object {
      // Signed but unreadable (e.g. a newer list format): never half-open it.
      throw const GateListError('format');
    }
  }

  static OfflineGate _parse(
    String payload,
    SimplePublicKey publicKey,
    Set<String>? inside,
  ) {
    final body = jsonDecode(payload) as Map<String, dynamic>;
    if (body['format'] != 'nafar-manifest-v2') {
      throw const GateListError('format');
    }
    return OfflineGate._(
      eventVenueId: body['event_venue_id'] as String,
      generatedAt: DateTime.tryParse(body['generated_at'] as String? ?? ''),
      valid: {for (final t in body['valid_tickets'] as List) t as String},
      codes: {
        for (final c in body['codes'] as List)
          (c as Map)['hash'] as String: [
            for (final t in c['tickets'] as List) t as String,
          ],
      },
      codeIterations: body['code_iterations'] as int,
      publicKey: publicKey,
      inside: inside,
    );
  }

  /// Checks a scanned QR payload; returns the ticket id when it is a genuine
  /// NAFAR ticket for this entrance, else null.
  Future<String?> ticketFromQr(String qr) async {
    final parts = qr.trim().split('.');
    if (parts.length != 4 || parts[0] != 'NAFAR2') return null;
    try {
      final ticket = uuidFromBytes(unb64u(parts[1]));
      final venue = uuidFromBytes(unb64u(parts[2]));
      final ok = await _ed25519.verify(
        utf8.encode('NAFAR2:$ticket:$venue'),
        signature: Signature(unb64u(parts[3]), publicKey: _publicKey),
      );
      if (!ok || venue != eventVenueId) return null;
      return ticket;
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  /// Decides at the gate. [qr] or [code] (the SMS backup code).
  Future<GateDecision> scan({
    String? qr,
    String? code,
    bool entry = true,
  }) async {
    String? ticket;
    if (qr != null) {
      ticket = await ticketFromQr(qr);
      if (ticket == null) return const GateDecision(GateResult.invalid);
      // Exits are always allowed for someone inside, even if the ticket was
      // cancelled meanwhile (same rule as the server).
      if (entry && !_valid.contains(ticket)) {
        return GateDecision(GateResult.revoked, ticketId: ticket);
      }
    } else {
      final norm = normalizeCode(code ?? '');
      if (norm == null) return const GateDecision(GateResult.invalid);
      final all = _codes[await _codeHash(norm)] ?? const <String>[];
      if (all.isEmpty) return const GateDecision(GateResult.invalid);
      if (entry) {
        final valid = all.where(_valid.contains).toList();
        if (valid.isEmpty) {
          return GateDecision(GateResult.revoked, ticketId: all.first);
        }
        final free = valid.where((t) => !inside.contains(t)).toList();
        ticket = free.isNotEmpty ? free.first : valid.first;
      } else {
        final within = all.where(inside.contains).toList();
        ticket = within.isNotEmpty ? within.first : all.first;
      }
    }
    if (entry) {
      if (inside.contains(ticket)) {
        return GateDecision(GateResult.alreadyInside, ticketId: ticket);
      }
      inside.add(ticket);
      return GateDecision(GateResult.accepted, ticketId: ticket);
    }
    // A gate never holds anyone in: they may have entered at another gate.
    // The server orders entries and exits by device time when they sync.
    inside.remove(ticket);
    return GateDecision(GateResult.accepted, ticketId: ticket);
  }

  Future<String> _codeHash(String code) async {
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: codeIterations,
      bits: 256,
    );
    final key = await kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(code)),
      nonce: utf8.encode('nafar-code:$eventVenueId'),
    );
    final bytes = await key.extractBytes();
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

enum GateResult {
  accepted('accepted'),
  invalid('rejected_invalid'),
  revoked('rejected_revoked'),
  alreadyInside('rejected_already_inside'),
  notInside('rejected_not_inside');

  const GateResult(this.apiValue);

  /// Sent to the server as `local_result` when syncing.
  final String apiValue;
}

class GateDecision {
  const GateDecision(this.result, {this.ticketId});
  final GateResult result;
  final String? ticketId;
}

class GateListError implements Exception {
  const GateListError(this.reason);
  final String reason;
  @override
  String toString() => 'GateListError($reason)';
}

const codeAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

/// Length of the SMS backup code (50 bits, shown as `XXXXX-XXXXX`).
const codeLength = 10;

/// Same normalisation as the server: only ASCII letters and digits count
/// (case, spaces, dashes ignored); O→0, I/L→1 (Crockford base32).
String? normalizeCode(String text) {
  final buf = StringBuffer();
  for (final ch in text.toUpperCase().split('')) {
    if (RegExp(r'[A-Z0-9]').hasMatch(ch)) {
      buf.write(switch (ch) { 'O' => '0', 'I' || 'L' => '1', _ => ch });
    }
  }
  final s = buf.toString();
  if (s.length != codeLength ||
      s.split('').any((c) => !codeAlphabet.contains(c))) {
    return null;
  }
  return s;
}

List<int> unb64u(String text) =>
    base64Url.decode(text.padRight((text.length + 3) ~/ 4 * 4, '='));

String uuidFromBytes(List<int> b) {
  if (b.length != 16) throw const FormatException('uuid length');
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
