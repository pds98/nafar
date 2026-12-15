import 'json.dart';

/// Nafar Impact: daaras validated by the committee, their needs, and
/// SIMULATED promises of support. No child's name or photo travels here:
/// a need says how many learners it helps, never who. No ranking.
class Daara {
  const Daara({
    required this.id,
    required this.name,
    required this.region,
    required this.city,
    this.description = '',
    this.riwayat = const <String>[],
    this.languages = const <String>[],
    this.learnersCount = 0,
    this.teachersCount = 0,
    this.status = 'approved',
    this.reviewNote = '',
    this.openNeeds = 0,
    this.isMine = false,
  });

  factory Daara.fromJson(Json j) => Daara(
        id: jString(j, 'id'),
        name: jString(j, 'name'),
        region: jString(j, 'region'),
        city: jString(j, 'city'),
        description: jString(j, 'description'),
        riwayat: _strings(j['riwayat']),
        languages: _strings(j['languages']),
        learnersCount: jInt(j, 'learners_count'),
        teachersCount: jInt(j, 'teachers_count'),
        status: jString(j, 'status', 'pending'),
        reviewNote: jString(j, 'review_note'),
        openNeeds: jInt(j, 'open_needs'),
        isMine: j['is_mine'] == true,
      );

  final String id;
  final String name;
  final String region;
  final String city;
  final String description;
  final List<String> riwayat;
  final List<String> languages;
  final int learnersCount;
  final int teachersCount;

  /// pending · approved · rejected · suspended
  final String status;

  /// The committee's note (only for the representative).
  final String reviewNote;
  final int openNeeds;
  final bool isMine;

  bool get isApproved => status == 'approved';
}

List<String> _strings(Object? v) =>
    v is List ? v.map((e) => e.toString()).toList() : const <String>[];

class Need {
  const Need({
    required this.id,
    required this.daaraId,
    required this.daaraName,
    required this.title,
    required this.category,
    required this.targetXof,
    this.region = '',
    this.city = '',
    this.description = '',
    this.pledgedXof = 0,
    this.learnersHelped = 0,
    this.status = 'open',
    this.reviewNote = '',
    this.report = '',
    this.isMine = false,
  });

  factory Need.fromJson(Json j) => Need(
        id: jString(j, 'id'),
        daaraId: jString(j, 'daara_id'),
        daaraName: jString(j, 'daara_name'),
        region: jString(j, 'region'),
        city: jString(j, 'city'),
        title: jString(j, 'title'),
        description: jString(j, 'description'),
        category: jString(j, 'category', 'other'),
        targetXof: jInt(j, 'target_xof'),
        pledgedXof: jInt(j, 'pledged_xof'),
        learnersHelped: jInt(j, 'learners_helped'),
        status: jString(j, 'status', 'pending'),
        reviewNote: jString(j, 'review_note'),
        report: jString(j, 'report'),
        isMine: j['is_mine'] == true,
      );

  final String id;
  final String daaraId;
  final String daaraName;
  final String region;
  final String city;
  final String title;
  final String description;

  /// food · books · lighting · water · health · shelter · teacher_support · other
  final String category;
  final int targetXof;

  /// Sum of active (simulated) promises.
  final int pledgedXof;
  final int learnersHelped;

  /// pending · open · funded · closed · rejected · withdrawn
  final String status;
  final String reviewNote;
  final String report;
  final bool isMine;

  int get remainingXof => (targetXof - pledgedXof).clamp(0, targetXof);
  double get progress =>
      targetXof == 0 ? 0 : (pledgedXof / targetXof).clamp(0, 1).toDouble();
  bool get isOpen => status == 'open';
}

class DaaraDetail {
  const DaaraDetail({required this.daara, this.needs = const <Need>[]});

  factory DaaraDetail.fromJson(Json j) => DaaraDetail(
        daara: Daara.fromJson(jMap(j, 'daara')),
        needs: jList(j, 'needs').map(Need.fromJson).toList(),
      );

  final Daara daara;
  final List<Need> needs;
}

/// A promise of support. Always simulated in this version: no money moves.
class Pledge {
  const Pledge({
    required this.id,
    required this.amountXof,
    required this.need,
    this.status = 'promised',
    this.simulated = true,
  });

  factory Pledge.fromJson(Json j) => Pledge(
        id: jString(j, 'id'),
        amountXof: jInt(j, 'amount_xof'),
        status: jString(j, 'status', 'promised'),
        simulated: j['simulated'] != false,
        need: Need.fromJson(jMap(j, 'need')),
      );

  final String id;
  final int amountXof;

  /// promised · cancelled
  final String status;
  final bool simulated;
  final Need need;

  bool get isActive => status == 'promised';
}

class ImpactSummary {
  const ImpactSummary({
    this.daaras = 0,
    this.openNeeds = 0,
    this.closedNeeds = 0,
    this.pledgedXof = 0,
    this.simulated = true,
  });

  factory ImpactSummary.fromJson(Json j) => ImpactSummary(
        daaras: jInt(j, 'daaras'),
        openNeeds: jInt(j, 'open_needs'),
        closedNeeds: jInt(j, 'closed_needs'),
        pledgedXof: jInt(j, 'pledged_xof'),
        simulated: j['simulated'] != false,
      );

  final int daaras;
  final int openNeeds;
  final int closedNeeds;
  final int pledgedXof;
  final bool simulated;
}
