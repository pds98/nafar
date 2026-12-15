import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/impact.dart';
import '../../../core/models/json.dart';

/// Version of the Impact charter a representative accepts (must match the
/// server).
const impactCharterVersion = '2026-12-impact';

class ImpactRepository {
  ImpactRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<ImpactSummary> summary() => _call(() async {
        final res = await _dio.get<Object?>('/impact/summary');
        return ImpactSummary.fromJson(asJson(res.data));
      });

  /// Open needs of approved daaras, newest first.
  Future<List<Need>> needs() => _call(() async {
        final res = await _dio.get<Object?>('/impact/needs');
        return asJsonList(res.data).map(Need.fromJson).toList();
      });

  Future<Need> need(String id) => _call(() async {
        final res =
            await _dio.get<Object?>('/impact/needs/${Uri.encodeComponent(id)}');
        return Need.fromJson(asJson(res.data));
      });

  /// Approved daaras, in alphabetical order.
  Future<List<Daara>> daaras() => _call(() async {
        final res = await _dio.get<Object?>('/impact/daaras');
        return asJsonList(res.data).map(Daara.fromJson).toList();
      });

  Future<DaaraDetail> daara(String id) => _call(() async {
        final res = await _dio
            .get<Object?>('/impact/daaras/${Uri.encodeComponent(id)}');
        return DaaraDetail.fromJson(asJson(res.data));
      });

  Future<List<Pledge>> myPledges() => _call(() async {
        final res = await _dio.get<Object?>('/impact/my/pledges');
        return asJsonList(res.data).map(Pledge.fromJson).toList();
      });

  Future<List<DaaraDetail>> myDaaras() => _call(() async {
        final res = await _dio.get<Object?>('/impact/my/daaras');
        return asJsonList(res.data).map(DaaraDetail.fromJson).toList();
      });

  /// A simulated promise. [idempotencyKey] makes a retried tap harmless.
  Future<Pledge> pledge(String needId, int amountXof,
          {required String idempotencyKey}) =>
      _call(() async {
        final res = await _dio.post<Object?>(
          '/impact/needs/${Uri.encodeComponent(needId)}/pledges',
          data: <String, dynamic>{'amount_xof': amountXof},
          options: idempotentOptions(idempotencyKey),
        );
        return Pledge.fromJson(asJson(res.data));
      });

  Future<void> cancelPledge(String id) => _call(() async {
        await _dio
            .post<Object?>('/impact/pledges/${Uri.encodeComponent(id)}/cancel');
      });

  Future<void> proposeDaara({
    required String name,
    required String region,
    required String city,
    String description = '',
    int learnersCount = 0,
    int teachersCount = 0,
  }) =>
      _call(() async {
        await _dio.post<Object?>('/impact/daaras', data: <String, dynamic>{
          'name': name,
          'region': region,
          'city': city,
          'description': description,
          'learners_count': learnersCount,
          'teachers_count': teachersCount,
          'adult_confirmed': true,
          'charter_version': impactCharterVersion,
        });
      });

  Future<void> createNeed(
    String daaraId, {
    required String title,
    required String category,
    required int targetXof,
    int learnersHelped = 0,
    String description = '',
  }) =>
      _call(() async {
        await _dio.post<Object?>(
            '/impact/daaras/${Uri.encodeComponent(daaraId)}/needs',
            data: <String, dynamic>{
              'title': title,
              'category': category,
              'target_xof': targetXof,
              'learners_helped': learnersHelped,
              'description': description,
            });
      });

  Future<void> closeNeed(String needId, String report) => _call(() async {
        await _dio.post<Object?>(
            '/impact/needs/${Uri.encodeComponent(needId)}/close',
            data: <String, dynamic>{'report': report});
      });

  Future<void> withdrawNeed(String needId) => _call(() async {
        await _dio.post<Object?>(
            '/impact/needs/${Uri.encodeComponent(needId)}/withdraw');
      });
}

final impactRepositoryProvider = Provider<ImpactRepository>(
  (ref) => ImpactRepository(ref.watch(dioProvider)),
);
