import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/json.dart';

/// Version of the parental consent text (must match the server).
const academyConsentVersion = '2026-12-academy';

class AcademyRepository {
  AcademyRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Surah>> surahs(String riwaya) => _call(() async {
        final res = await _dio.get<Object?>('/academy/surahs',
            queryParameters: <String, dynamic>{'riwaya': riwaya});
        return asJsonList(res.data).map(Surah.fromJson).toList();
      });

  Future<List<Course>> courses() => _call(() async {
        final res = await _dio.get<Object?>('/academy/courses');
        return asJsonList(res.data).map(Course.fromJson).toList();
      });

  Future<List<Learner>> learners() => _call(() async {
        final res = await _dio.get<Object?>('/academy/learners');
        return asJsonList(res.data).map(Learner.fromJson).toList();
      });

  Future<List<Enrollment>> enrollments() => _call(() async {
        final res = await _dio.get<Object?>('/academy/enrollments');
        return asJsonList(res.data).map(Enrollment.fromJson).toList();
      });

  /// An adult for themself ([isSelf]) or a parent for a child.
  Future<Learner> createLearner({
    required bool isSelf,
    required String fullName,
    required DateTime birthDate,
  }) =>
      _call(() async {
        final res = await _dio
            .post<Object?>('/academy/learners', data: <String, dynamic>{
          'is_self': isSelf,
          'full_name': fullName,
          'birth_date': '${birthDate.year.toString().padLeft(4, '0')}-'
              '${birthDate.month.toString().padLeft(2, '0')}-'
              '${birthDate.day.toString().padLeft(2, '0')}',
        });
        return Learner.fromJson(asJson(res.data));
      });

  Future<Enrollment> enroll(String courseId, String learnerId,
          {bool consent = false}) =>
      _call(() async {
        final res = await _dio.post<Object?>(
            '/academy/courses/${Uri.encodeComponent(courseId)}/enroll',
            data: <String, dynamic>{
              'learner_id': learnerId,
              if (consent)
                'consent': <String, dynamic>{
                  'accepted': true,
                  'text_version': academyConsentVersion,
                },
            });
        return Enrollment.fromJson(asJson(res.data));
      });

  String _step(String enrollmentId, String stepId) =>
      '/academy/enrollments/${Uri.encodeComponent(enrollmentId)}'
      '/steps/${Uri.encodeComponent(stepId)}';

  /// "learning" or "ready". Only the teacher validates.
  Future<void> setStepState(String enrollmentId, String stepId, String state) =>
      _call(() async {
        await _dio.put<Object?>(_step(enrollmentId, stepId),
            data: <String, dynamic>{'state': state});
      });

  /// "good" or "hard".
  Future<void> review(String enrollmentId, String stepId, String result) =>
      _call(() async {
        await _dio.post<Object?>('${_step(enrollmentId, stepId)}/review',
            data: <String, dynamic>{'result': result});
      });

  Future<void> withdraw(String enrollmentId) => _call(() async {
        await _dio.post<Object?>(
            '/academy/enrollments/${Uri.encodeComponent(enrollmentId)}/withdraw');
      });
}

final academyRepositoryProvider = Provider<AcademyRepository>(
  (ref) => AcademyRepository(ref.watch(dioProvider)),
);
