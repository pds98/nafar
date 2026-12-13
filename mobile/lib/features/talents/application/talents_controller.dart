import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/models/talent.dart';
import '../data/audio_picker.dart';
import '../data/talents_repository.dart';
import '../data/tus_uploader.dart';

class UploadProgress {
  const UploadProgress({
    required this.sent,
    required this.total,
    this.running = true,
    this.failed = false,
  });

  final int sent;
  final int total;
  final bool running;

  /// Stopped after repeated network errors: "resume" continues from [sent].
  final bool failed;

  int get percent => total == 0 ? 0 : (sent * 100 ~/ total);
}

class TalentsState {
  const TalentsState({
    this.loading = true,
    this.competitions = const <Competition>[],
    this.candidates = const <Candidate>[],
    this.submissions = const <TalentSubmission>[],
    this.uploads = const <String, UploadProgress>{},
    this.error,
  });

  final bool loading;
  final List<Competition> competitions;
  final List<Candidate> candidates;
  final List<TalentSubmission> submissions;
  final Map<String, UploadProgress> uploads;
  final Object? error;

  List<Competition> get openCompetitions =>
      competitions.where((c) => c.isOpen).toList();

  TalentsState copyWith({
    bool? loading,
    List<Competition>? competitions,
    List<Candidate>? candidates,
    List<TalentSubmission>? submissions,
    Map<String, UploadProgress>? uploads,
    Object? error,
    bool clearError = false,
  }) =>
      TalentsState(
        loading: loading ?? this.loading,
        competitions: competitions ?? this.competitions,
        candidates: candidates ?? this.candidates,
        submissions: submissions ?? this.submissions,
        uploads: uploads ?? this.uploads,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Applications to Nafar Talents: candidates, consent, auditions, uploads.
class TalentsController extends StateNotifier<TalentsState> {
  TalentsController(this._repo, this._pick) : super(const TalentsState()) {
    unawaited(load());
  }

  final TalentsRepository _repo;
  final AudioPicker _pick;
  final Map<String, UploadSource> _sources = <String, UploadSource>{};
  final Map<String, TusUploader> _uploaders = <String, TusUploader>{};

  void _patch(TalentsState Function(TalentsState) f) {
    if (mounted) state = f(state);
  }

  Future<void> load() async {
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        _repo.competitions(),
        _repo.candidates(),
        _repo.submissions(),
      ]);
      _patch((s) => s.copyWith(
            loading: false,
            competitions: results[0] as List<Competition>,
            candidates: results[1] as List<Candidate>,
            submissions: results[2] as List<TalentSubmission>,
            clearError: true,
          ));
    } on ApiException catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e));
    }
  }

  /// Creates the candidate when needed, then the audition. Returns its id.
  Future<String> apply({
    required Competition competition,
    Candidate? existing,
    bool isSelf = true,
    String? fullName,
    DateTime? birthDate,
    String? region,
    bool consent = false,
  }) async {
    final candidate = existing ??
        await _repo.createCandidate(
          isSelf: isSelf,
          fullName: fullName!,
          birthDate: birthDate!,
          region: region!,
          consent: consent,
        );
    final sub =
        await _repo.apply(competition.id, candidate.id, competition.riwaya);
    await load();
    return sub.id;
  }

  /// Chooses a recording and sends it. Resumes where the server stopped.
  Future<void> sendRecording(String submissionId) async {
    final source = _sources[submissionId] ?? await _pick();
    if (source == null || !mounted) return;
    _sources[submissionId] = source;
    final uploader = _uploaders[submissionId] ??= _repo.uploader();
    _setUpload(submissionId, UploadProgress(sent: 0, total: source.length));
    try {
      await uploader.upload(submissionId, source,
          onProgress: (sent, total) => _setUpload(
              submissionId, UploadProgress(sent: sent, total: total)));
      _sources.remove(submissionId);
      _clearUpload(submissionId);
      await load();
    } on Object catch (e) {
      if (!mounted)
        return; // left the screen: it resumes from the server's offset next time
      final last = state.uploads[submissionId];
      _setUpload(
        submissionId,
        UploadProgress(
          sent: last?.sent ?? 0,
          total: source.length,
          running: false,
          failed: true,
        ),
      );
      _patch((s) => s.copyWith(error: ApiException.from(e)));
    }
  }

  void _setUpload(String id, UploadProgress p) => _patch((s) =>
      s.copyWith(uploads: <String, UploadProgress>{...s.uploads, id: p}));

  void _clearUpload(String id) => _patch((s) =>
      s.copyWith(uploads: <String, UploadProgress>{...s.uploads}..remove(id)));

  /// The parent withdraws consent: unpublished auditions are removed and
  /// their recordings deleted on the server.
  Future<void> revokeConsent(String candidateId) async {
    try {
      await _repo.revokeConsent(candidateId);
      await load();
    } on ApiException catch (e) {
      _patch((s) => s.copyWith(error: e));
    }
  }

  Future<void> withdraw(String submissionId) async {
    _uploaders.remove(submissionId)?.cancel();
    try {
      await _repo.withdraw(submissionId);
      await load();
    } on ApiException catch (e) {
      _patch((s) => s.copyWith(error: e));
    }
  }

  @override
  void dispose() {
    for (final u in _uploaders.values) {
      u.cancel();
    }
    super.dispose();
  }
}

final talentsControllerProvider =
    StateNotifierProvider.autoDispose<TalentsController, TalentsState>(
  (ref) => TalentsController(
    ref.watch(talentsRepositoryProvider),
    ref.watch(audioPickerProvider),
  ),
);
