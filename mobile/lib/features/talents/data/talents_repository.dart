import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/talent.dart';
import 'tus_uploader.dart';

/// Version of the consent text shown to parents (must match the server).
const consentTextVersion = '2026-12';

class TalentsRepository {
  TalentsRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Competition>> competitions() => _call(() async {
        final res = await _dio.get<Object?>('/competitions');
        return asJsonList(res.data).map(Competition.fromJson).toList();
      });

  Future<List<Candidate>> candidates() => _call(() async {
        final res = await _dio.get<Object?>('/talent/candidates');
        return asJsonList(res.data).map(Candidate.fromJson).toList();
      });

  /// An adult for themself ([isSelf]) or a parent for a minor, with consent.
  Future<Candidate> createCandidate({
    required bool isSelf,
    required String fullName,
    required DateTime birthDate,
    required String region,
    bool consent = false,
  }) =>
      _call(() async {
        final res = await _dio
            .post<Object?>('/talent/candidates', data: <String, dynamic>{
          'is_self': isSelf,
          'full_name': fullName,
          'birth_date': _day(birthDate),
          'region': region,
          if (!isSelf && consent)
            'consent': <String, dynamic>{
              'accepted': true,
              'text_version': consentTextVersion,
            },
        });
        return Candidate.fromJson(asJson(res.data));
      });

  Future<Candidate> revokeConsent(String candidateId) => _call(() async {
        final res = await _dio.post<Object?>(
            '/talent/candidates/${Uri.encodeComponent(candidateId)}/consent/revoke');
        return Candidate.fromJson(asJson(res.data));
      });

  Future<List<TalentSubmission>> submissions() => _call(() async {
        final res = await _dio.get<Object?>('/talent/submissions');
        return asJsonList(res.data).map(TalentSubmission.fromJson).toList();
      });

  Future<TalentSubmission> apply(
          String competitionId, String candidateId, String riwaya) =>
      _call(() async {
        final res = await _dio.post<Object?>(
          '/competitions/${Uri.encodeComponent(competitionId)}/submissions',
          data: <String, dynamic>{
            'candidate_id': candidateId,
            'riwaya': riwaya
          },
        );
        return TalentSubmission.fromJson(asJson(res.data));
      });

  Future<TalentSubmission> withdraw(String submissionId) => _call(() async {
        final res = await _dio.post<Object?>(
            '/talent/submissions/${Uri.encodeComponent(submissionId)}/withdraw');
        return TalentSubmission.fromJson(asJson(res.data));
      });

  TusUploader uploader() => TusUploader(DioTusTransport(_dio));

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

final talentsRepositoryProvider = Provider<TalentsRepository>(
    (ref) => TalentsRepository(ref.watch(dioProvider)));
