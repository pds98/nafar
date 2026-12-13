import 'json.dart';

/// Nafar Talents (increment 6). Identity stays on this side; jurors never see it.
enum CompetitionStatus { draft, open, judging, published, unknown }

enum SubmissionStatus {
  uploading,
  processing,
  ready,
  duplicate,
  rejected,
  withdrawn,
  unknown
}

T _enumOf<T extends Enum>(List<T> values, String raw, T fallback) =>
    values.firstWhere((v) => v.name == raw, orElse: () => fallback);

class Competition {
  const Competition({
    required this.id,
    required this.title,
    required this.description,
    required this.riwaya,
    required this.status,
    required this.closesAt,
    this.minAge,
    this.maxAge,
  });

  factory Competition.fromJson(Json j) => Competition(
        id: jString(j, 'id'),
        title: jString(j, 'title'),
        description: jString(j, 'description'),
        riwaya: jString(j, 'riwaya', 'hafs'),
        status: _enumOf(CompetitionStatus.values, jString(j, 'status'),
            CompetitionStatus.unknown),
        closesAt: jDate(j, 'closes_at') ?? DateTime.now(),
        minAge: jIntOrNull(j, 'min_age'),
        maxAge: jIntOrNull(j, 'max_age'),
      );

  final String id;
  final String title;
  final String description;

  /// "hafs" or "warsh": a competition never mixes them.
  final String riwaya;
  final CompetitionStatus status;
  final DateTime closesAt;
  final int? minAge;
  final int? maxAge;

  bool get isOpen =>
      status == CompetitionStatus.open && closesAt.isAfter(DateTime.now());
}

class Candidate {
  const Candidate({
    required this.id,
    required this.isSelf,
    required this.fullName,
    required this.birthDate,
    required this.region,
    required this.isMinor,
    required this.consentActive,
  });

  factory Candidate.fromJson(Json j) => Candidate(
        id: jString(j, 'id'),
        isSelf: j['is_self'] == true,
        fullName: jString(j, 'full_name'),
        birthDate:
            DateTime.tryParse(jString(j, 'birth_date')) ?? DateTime(2000),
        region: jString(j, 'region'),
        isMinor: j['is_minor'] == true,
        consentActive: j['consent_active'] == true,
      );

  final String id;
  final bool isSelf;
  final String fullName;
  final DateTime birthDate;
  final String region;
  final bool isMinor;

  /// Parental consent in force (minors only).
  final bool consentActive;
}

class TalentSubmission {
  const TalentSubmission({
    required this.id,
    required this.competitionId,
    required this.competitionTitle,
    required this.competitionStatus,
    required this.candidateId,
    required this.candidateName,
    required this.status,
    this.statusReason,
    this.uploadOffset,
    this.uploadLength,
    this.decision,
    this.meanTotal,
    this.feedback,
  });

  factory TalentSubmission.fromJson(Json j) => TalentSubmission(
        id: jString(j, 'id'),
        competitionId: jString(j, 'competition_id'),
        competitionTitle: jString(j, 'competition_title'),
        competitionStatus: _enumOf(CompetitionStatus.values,
            jString(j, 'competition_status'), CompetitionStatus.unknown),
        candidateId: jString(j, 'candidate_id'),
        candidateName: jString(j, 'candidate_name'),
        status: _enumOf(SubmissionStatus.values, jString(j, 'status'),
            SubmissionStatus.unknown),
        statusReason: jStringOrNull(j, 'status_reason'),
        uploadOffset: jIntOrNull(j, 'upload_offset'),
        uploadLength: jIntOrNull(j, 'upload_length'),
        decision: jStringOrNull(j, 'decision'),
        meanTotal: (j['mean_total'] as num?)?.toDouble(),
        feedback: j['feedback'] is List
            ? (j['feedback'] as List).map((e) => e.toString()).toList()
            : null,
      );

  final String id;
  final String competitionId;
  final String competitionTitle;
  final CompetitionStatus competitionStatus;
  final String candidateId;
  final String candidateName;
  final SubmissionStatus status;
  final String? statusReason;
  final int? uploadOffset;
  final int? uploadLength;

  /// Only once results are published: "qualified" or "not_qualified".
  final String? decision;
  final double? meanTotal;

  /// Written feedback of the jurors (anonymous), after publication only.
  final List<String>? feedback;
}
