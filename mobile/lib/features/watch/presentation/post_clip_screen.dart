import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../../talents/data/tus_uploader.dart';
import '../application/watch_controllers.dart';
import '../data/watch_repository.dart';
import 'watch_widgets.dart';


/// Posting a recitation video: pick it, say which verses, send it in
/// resumable pieces. A reviewer checks it before it appears in the feed.
/// When a child recites, the video becomes sound only (no face shown).
class PostClipScreen extends ConsumerStatefulWidget {
  const PostClipScreen({super.key, this.initial});

  /// The video just filmed, when the camera was opened before this page.
  final UploadSource? initial;

  @override
  ConsumerState<PostClipScreen> createState() => _PostClipScreenState();
}

class _PostClipScreenState extends ConsumerState<PostClipScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _from = TextEditingController();
  final _to = TextEditingController();
  String _riwaya = 'hafs';
  int? _surah;
  bool _child = false;
  bool _private = false;
  bool _consent = false;
  bool _talents = true;
  late UploadSource? _source = widget.initial;
  TusUploader? _uploader;
  double? _progress;
  Object? _error;
  bool _done = false;

  @override
  void dispose() {
    _uploader?.cancel();
    _title.dispose();
    _description.dispose();
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  bool get _busy => _progress != null && !_done;

  bool get _ready =>
      _source != null && _title.text.trim().length >= 3 && (!_child || _consent) && !_busy;

  Future<void> _pick(Provider<VideoPicker> from) async {
    try {
      final src = await ref.read(from)();
      if (src != null && mounted) setState(() => _source = src);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.filmUnavailable)));
      }
    }
  }

  Future<void> _send() async {
    final repo = ref.read(watchRepositoryProvider);
    final src = _source!;
    setState(() {
      _error = null;
      _progress = 0;
      _done = false;
    });
    try {
      final from = int.tryParse(_from.text.trim());
      final to = int.tryParse(_to.text.trim());
      final (clip, url) = await repo.createClip(
        title: _title.text.trim(),
        description: _description.text.trim(),
        riwaya: _riwaya,
        length: src.length,
        surah: _surah,
        ayahFrom: _surah == null ? null : from,
        ayahTo: _surah == null ? null : (to ?? from),
        featuresMinor: _child,
        private: _private,
        inTalents: _talents && !_private,
      );
      final up = _uploader = repo.uploader(url);
      await up.upload(clip.id, src, onProgress: (sent, total) {
        if (mounted) setState(() => _progress = total == 0 ? 1 : sent / total);
      });
      if (!mounted) return;
      setState(() => _done = true);
      ref.invalidate(myClipsProvider);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _progress = null;
        });
      }
    }
  }

  void _reset() => setState(() {
        _title.clear();
        _description.clear();
        _from.clear();
        _to.clear();
        _surah = null;
        _child = false;
        _consent = false;
        _talents = true;
        _source = null;
        _progress = null;
        _done = false;
      });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surahs = ref.watch(surahListProvider(_riwaya));
    final mine = ref.watch(myClipsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.createVideo)),
      body: ListView(
        padding: const EdgeInsets.all(NafarSpacing.gutter),
        children: <Widget>[
          if (_done)
            Card(
              key: const Key('post-done'),
              color: NafarColors.successBg,
              child: Padding(
                padding: const EdgeInsets.all(NafarSpacing.cardPad),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(l10n.postSent, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: NafarSpacing.xs),
                  Text(l10n.postSentHint),
                  const SizedBox(height: NafarSpacing.sm),
                  OutlinedButton(onPressed: _reset, child: Text(l10n.postAnother)),
                ]),
              ),
            )
          else ...<Widget>[
            InkWell(
              key: const Key('post-film'),
              borderRadius: BorderRadius.circular(NafarRadius.card),
              onTap: _busy ? null : () => _pick(videoCameraProvider),
              child: Container(
                height: 150,
                decoration: BoxDecoration(
                  gradient: recitalGradient,
                  borderRadius: BorderRadius.circular(NafarRadius.card),
                ),
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    Icon(_source == null ? Icons.videocam_outlined : Icons.check_circle,
                        color: NafarBrand.gold, size: 40),
                    const SizedBox(height: NafarSpacing.sm),
                    Text(
                      _source == null
                          ? l10n.filmTitle
                          : l10n.postPicked((_source!.length / (1024 * 1024)).toStringAsFixed(1)),
                      style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w700),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: NafarSpacing.sm),
            Row(children: <Widget>[
              if (_source != null) ...<Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('post-refilm'),
                    icon: const Icon(Icons.videocam_outlined),
                    label: FittedBox(fit: BoxFit.scaleDown, child: Text(l10n.filmAgain)),
                    onPressed: _busy ? null : () => _pick(videoCameraProvider),
                  ),
                ),
                const SizedBox(width: NafarSpacing.sm),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('post-pick'),
                  icon: const Icon(Icons.video_library_outlined),
                  label: FittedBox(fit: BoxFit.scaleDown, child: Text(l10n.postPick)),
                  onPressed: _busy ? null : () => _pick(videoPickerProvider),
                ),
              ),
            ]),
            const SizedBox(height: NafarSpacing.sm),
            Text(l10n.postLimits, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: NafarSpacing.lg),
            TextField(
              key: const Key('post-title'),
              controller: _title,
              maxLength: 120,
              decoration: InputDecoration(labelText: l10n.postTitle),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _description,
              maxLength: 500,
              maxLines: 2,
              decoration: InputDecoration(labelText: l10n.postDescription),
            ),
            const SizedBox(height: NafarSpacing.sm),
            SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'hafs', label: Text('Hafs')),
                ButtonSegment<String>(value: 'warsh', label: Text('Warsh')),
              ],
              selected: <String>{_riwaya},
              onSelectionChanged: (v) => setState(() {
                _riwaya = v.first;
                _surah = null;
              }),
            ),
            const SizedBox(height: NafarSpacing.md),
            surahs.when(
              data: (list) => DropdownButtonFormField<int?>(
                key: const Key('post-surah'),
                isExpanded: true,
                value: _surah,
                decoration: InputDecoration(labelText: l10n.postSurah),
                items: <DropdownMenuItem<int?>>[
                  DropdownMenuItem<int?>(value: null, child: Text(l10n.postSurahNone)),
                  for (final su in list)
                    DropdownMenuItem<int?>(
                        value: su.number, child: Text('${su.number}. ${su.nameTranslit} · ${su.nameAr}')),
                ],
                onChanged: (v) => setState(() => _surah = v),
              ),
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => WatchErrorText(e),
            ),
            if (_surah != null)
              Row(children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('post-from'),
                    controller: _from,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: l10n.postAyahFrom),
                  ),
                ),
                const SizedBox(width: NafarSpacing.md),
                Expanded(
                  child: TextField(
                    controller: _to,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: l10n.postAyahTo),
                  ),
                ),
              ]),
            const SizedBox(height: NafarSpacing.md),
            CheckboxListTile(
              key: const Key('post-child'),
              contentPadding: EdgeInsets.zero,
              value: _child,
              title: Text(l10n.postChild),
              subtitle: Text(l10n.postChildHint),
              onChanged: (v) => setState(() {
                _child = v ?? false;
                if (!_child) _consent = false;
              }),
            ),
            if (_child)
              CheckboxListTile(
                key: const Key('post-consent'),
                contentPadding: EdgeInsets.zero,
                value: _consent,
                title: Text(l10n.postConsent),
                onChanged: (v) => setState(() => _consent = v ?? false),
              ),
            SwitchListTile(
              key: const Key('post-private'),
              contentPadding: EdgeInsets.zero,
              value: _private,
              secondary: Icon(_private ? Icons.lock_outline : Icons.public),
              title: Text(l10n.postPrivate),
              subtitle: Text(_private ? l10n.postPrivateHint : l10n.postPublicHint),
              onChanged: (v) => setState(() => _private = v),
            ),
            if (!_private)
              SwitchListTile(
                key: const Key('post-talents'),
                contentPadding: EdgeInsets.zero,
                value: _talents,
                secondary: const Icon(Icons.star_outline),
                title: Text(l10n.postInTalents),
                subtitle: Text(l10n.postInTalentsHint),
                onChanged: (v) => setState(() => _talents = v),
              ),
            if (_error != null) WatchErrorText(_error!),
            if (_busy) ...<Widget>[
              LinearProgressIndicator(key: const Key('post-progress'), value: _progress),
              const SizedBox(height: NafarSpacing.xs),
              Text(l10n.postSending(((_progress ?? 0) * 100).round())),
            ],
            const SizedBox(height: NafarSpacing.md),
            FilledButton.icon(
              key: const Key('post-send'),
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text(_error != null ? l10n.postRetry : l10n.postSend),
              onPressed: _ready ? _send : null,
            ),
            const SizedBox(height: NafarSpacing.sm),
            Text(l10n.postReviewNote, style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: NafarSpacing.section),
          Text(l10n.postMine, style: Theme.of(context).textTheme.titleMedium),
          mine.when(
            data: (clips) => clips.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: NafarSpacing.sm),
                    child: Text(l10n.postMineEmpty),
                  )
                : Column(children: <Widget>[for (final c in clips) _MyClipTile(clip: c)]),
            loading: () => const Padding(
                padding: EdgeInsets.all(NafarSpacing.lg), child: Center(child: CircularProgressIndicator())),
            error: (e, _) => WatchErrorText(e),
          ),
        ],
      ),
    );
  }
}

class _MyClipTile extends ConsumerWidget {
  const _MyClipTile({required this.clip});

  final WatchClip clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final (label, color) = switch (clip.status) {
      ClipStatus.uploading => (l10n.clipUploading, NafarColors.warning),
      ClipStatus.processing => (l10n.clipProcessing, NafarColors.info),
      ClipStatus.pendingReview => (l10n.clipPendingReview, NafarColors.warning),
      ClipStatus.published => (l10n.clipPublished, NafarColors.success),
      ClipStatus.private => (l10n.clipPrivate, NafarColors.info),
      ClipStatus.rejected => (l10n.clipRejected, NafarColors.danger),
      ClipStatus.removed => (l10n.clipRemoved, NafarColors.textMuted),
    };
    return ListTile(
      key: Key('my-clip-${clip.id}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(clip.audioOnly ? Icons.graphic_eq : Icons.play_circle_outline, color: NafarColors.primary),
      title: Text(clip.title),
      subtitle: Text(<String>[
        label,
        if (clip.inTalents && !clip.isPrivate) l10n.talentStageTitle,
        if (clip.reference != null) clip.reference!,
        if (clip.statusReason.isNotEmpty) clip.statusReason,
      ].join(' · '), style: TextStyle(color: color)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        if (const <ClipStatus>[ClipStatus.private, ClipStatus.published, ClipStatus.pendingReview]
            .contains(clip.status))
          IconButton(
            key: Key('my-clip-visibility-${clip.id}'),
            tooltip: clip.isPrivate ? l10n.clipMakePublic : l10n.clipMakePrivate,
            icon: Icon(clip.isPrivate ? Icons.lock_outline : Icons.public),
            onPressed: () async {
              await ref.read(watchRepositoryProvider).setVisibility(clip.id, private: !clip.isPrivate);
              ref.invalidate(myClipsProvider);
            },
          ),
        if (!clip.isPrivate &&
            const <ClipStatus>[ClipStatus.processing, ClipStatus.published, ClipStatus.pendingReview]
                .contains(clip.status))
          IconButton(
            key: Key('my-clip-talents-${clip.id}'),
            tooltip: clip.inTalents ? l10n.clipLeaveTalents : l10n.clipAddTalents,
            icon: Icon(clip.inTalents ? Icons.star : Icons.star_outline,
                color: clip.inTalents ? NafarBrand.gold : null),
            onPressed: () async {
              await ref.read(watchRepositoryProvider).setInTalents(clip.id, on: !clip.inTalents);
              ref.invalidate(myClipsProvider);
              ref.invalidate(talentsPageProvider);
            },
          ),
        IconButton(
          tooltip: l10n.watchDelete,
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            await ref.read(watchRepositoryProvider).deleteClip(clip.id);
            ref.invalidate(myClipsProvider);
          },
        ),
      ]),
    );
  }
}
