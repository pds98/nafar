import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/models/watch.dart';
import '../../../core/router/open_page.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../mushaf/application/book_controllers.dart';
import '../../watch/presentation/feed_screen.dart' show clipPlayerFactoryProvider;
import '../application/downloads_controller.dart';

String formatBytes(BuildContext context, int b) {
  final octet = intlLocaleFor(Localizations.localeOf(context)) == 'fr' ? 'o' : 'B';
  if (b < 1024 * 1024) return '${(b / 1024).ceil()} K$octet';
  if (b < 1024 * 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(1)} M$octet';
  return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} G$octet';
}

/// What is kept on this phone to listen and watch without network.
class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(downloadsProvider);
    final ctrl = ref.read(downloadsProvider.notifier);
    final surahs = s.surahs.values.toList()..sort((a, b) => a.surah.compareTo(b.surah));
    final clips = s.clips.values.toList();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.offlineTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.md, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          Text(l10n.offlineIntro),
          if (kIsWeb) ...<Widget>[
            const SizedBox(height: NafarSpacing.sm),
            Text(l10n.offlineWebNote, style: const TextStyle(color: NafarColors.textMuted)),
          ],
          const SizedBox(height: NafarSpacing.sm),
          Text(l10n.offlineUsed(formatBytes(context, s.bytes)), key: const Key('offline-used'), style: theme.textTheme.bodySmall),
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.offlineSurahs, style: theme.textTheme.titleMedium),
          if (surahs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: NafarSpacing.sm),
              child: Text(l10n.offlineNoSurah, key: const Key('offline-no-surah'),
                  style: const TextStyle(color: NafarColors.textMuted)),
            ),
          for (final d in surahs)
            ListTile(
              key: Key('offline-surah-${d.id}'),
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: NafarColors.primary.withValues(alpha: 0.08),
                child: Text('${d.surah}', style: const TextStyle(color: NafarColors.primary)),
              ),
              title: Text('${d.name} · ${d.riwaya == 'warsh' ? 'Warsh' : 'Hafs'}'),
              subtitle: Text('${d.reciterName} · ${formatBytes(context, d.bytes)}'),
              trailing: IconButton(
                key: Key('offline-delete-${d.id}'),
                tooltip: l10n.offlineDelete,
                icon: const Icon(Icons.delete_outline),
                onPressed: () => ctrl.removeSurah(d.id),
              ),
              onTap: () => context.push(Routes.mushafSurah(d.surah, d.riwaya)),
            ),
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.offlineClips, style: theme.textTheme.titleMedium),
          if (clips.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: NafarSpacing.sm),
              child: Text(l10n.offlineNoClip, key: const Key('offline-no-clip'),
                  style: const TextStyle(color: NafarColors.textMuted)),
            ),
          for (final c in clips)
            ListTile(
              key: Key('offline-clip-${c.id}'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(c.audioOnly ? Icons.graphic_eq : Icons.play_circle_outline, size: 36,
                  color: NafarColors.primary),
              title: Text(c.title),
              subtitle: Text('${c.author} · ${formatBytes(context, c.bytes)}'),
              trailing: IconButton(
                key: Key('offline-delete-clip-${c.id}'),
                tooltip: l10n.offlineDelete,
                icon: const Icon(Icons.delete_outline),
                onPressed: () => ctrl.removeClip(c.id),
              ),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => OfflineClipScreen(clip: c))),
            ),
        ],
      ),
    );
  }
}

/// A downloaded video, played from the phone.
class OfflineClipScreen extends ConsumerStatefulWidget {
  const OfflineClipScreen({super.key, required this.clip});
  final ClipDownload clip;

  @override
  ConsumerState<OfflineClipScreen> createState() => _OfflineClipScreenState();
}

class _OfflineClipScreenState extends ConsumerState<OfflineClipScreen> {
  VideoPlayerController? _video;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final url = await ref.read(downloadsProvider.notifier).clipUrl(widget.clip.id);
    if (url == null || !mounted) return;
    final v = ref.read(clipPlayerFactoryProvider)(url);
    if (v == null) return;
    await v.initialize();
    if (!mounted) {
      await v.dispose();
      return;
    }
    await v.setLooping(true);
    await v.play();
    setState(() => _video = v);
  }

  @override
  void dispose() {
    unawaited(_video?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = _video;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
          backgroundColor: Colors.black, foregroundColor: NafarBrand.ivory, title: Text(widget.clip.title)),
      body: Center(
        child: v == null
            ? const CircularProgressIndicator(color: NafarBrand.gold)
            : GestureDetector(
                onTap: () => setState(() => v.value.isPlaying ? v.pause() : v.play()),
                child: widget.clip.audioOnly
                    ? const Icon(Icons.graphic_eq, size: 96, color: NafarBrand.gold)
                    : AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v)),
              ),
      ),
    );
  }
}

/// Download (or remove) one surah with the chosen reciter; shows the progress.
class SurahDownloadButton extends ConsumerWidget {
  const SurahDownloadButton({super.key, required this.surah, required this.reciter});

  final Surah surah;
  final Reciter reciter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(downloadsProvider);
    final id = SurahDownload.idOf(surah.number, reciter.id);
    final running = s.running[id];
    final done = s.surahs.containsKey(id);
    if (running != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.sm),
        child: Tooltip(
          message: l10n.offlineDownloading((running * 100).round()),
          child: SizedBox(
              width: 24, height: 24, child: CircularProgressIndicator(key: const Key('surah-downloading'), value: running)),
        ),
      );
    }
    return IconButton(
      key: Key(done ? 'surah-downloaded' : 'surah-download'),
      tooltip: done ? l10n.offlineDownloaded : l10n.offlineDownload,
      icon: Icon(done ? Icons.download_done : Icons.download_outlined),
      onPressed: done
          ? () => context.openPage(Routes.offline)
          : () async {
              final lang = Localizations.localeOf(context).languageCode;
              final index = reciter.riwaya == 'hafs' ? ref.read(mushafIndexProvider).valueOrNull : null;
              final ok = await ref
                  .read(downloadsProvider.notifier)
                  .downloadSurah(surah, reciter, lang: lang == 'ar' ? 'fr' : lang, index: index);
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(kIsWeb ? l10n.offlineSourceRefused : l10n.offlineFailed)));
              }
            },
    );
  }
}

/// Download one video from the feed, to watch it without network.
class ClipDownloadButton extends ConsumerWidget {
  const ClipDownloadButton({super.key, required this.clip, this.color});

  final WatchClip clip;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(downloadsProvider);
    final running = s.running[ClipDownload.keyOf(clip.id)];
    final done = s.clips.containsKey(clip.id);
    if (clip.videoUrl == null) return const SizedBox.shrink();
    return IconButton(
      key: const Key('clip-download'),
      color: color,
      tooltip: done ? l10n.offlineDownloaded : l10n.offlineDownload,
      icon: running != null
          ? SizedBox(width: 24, height: 24, child: CircularProgressIndicator(value: running, color: color))
          : Icon(done ? Icons.download_done : Icons.download_outlined),
      onPressed: running != null
          ? null
          : done
              ? () => context.openPage(Routes.offline)
              : () async {
                  final ok = await ref.read(downloadsProvider.notifier).downloadClip(clip);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.offlineFailed)));
                  }
                },
    );
  }
}
