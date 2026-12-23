import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/watch_controllers.dart';
import '../application/on_air.dart';
import 'live_stage_screen.dart';
import 'rtc_view.dart';
import 'watch_widgets.dart';

/// Host only, while on air: send the recital from this phone (camera or sound only), or read the
/// encoder settings (OBS). The addresses are secrets, fetched when needed and never kept.
class BroadcastPanel extends ConsumerStatefulWidget {
  const BroadcastPanel({super.key, required this.recital});
  final Recital recital;

  @override
  ConsumerState<BroadcastPanel> createState() => _BroadcastPanelState();
}

class _BroadcastPanelState extends ConsumerState<BroadcastPanel> {
  bool _camera = true;
  bool _busy = false;
  Object? _error;
  RecitalIngest? _ingest;
  bool _showKey = false;

  RecitalController get _ctrl => ref.read(recitalControllerProvider(widget.recital.id).notifier);

  /// Starts sending, then opens the live in full screen. The live goes on after leaving this
  /// screen: it stops only from Stop or the end of the recital.
  Future<void> _start() async {
    final r = widget.recital;
    final ok = await ref.read(onAirProvider.notifier).start(r.id,
        camera: _camera,
        address: () async => r.simulated ? null : (await _ctrl.ingest()).webrtcUrl,
        tell: _ctrl.setMedia);
    if (ok && mounted) await LiveStageScreen.open(context, r.id);
  }

  Future<void> _loadEncoder() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final i = await _ctrl.ingest();
      if (mounted) setState(() => _ingest = i);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _secret(String label, String value, {bool hidden = false}) {
    final l10n = context.l10n;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(label),
      subtitle: SelectableText(hidden && !_showKey ? '••••••••••••' : value,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        if (hidden)
          IconButton(
            tooltip: l10n.broadcastShowKey,
            icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showKey = !_showKey),
          ),
        IconButton(
          tooltip: l10n.broadcastCopy,
          icon: const Icon(Icons.copy),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: value));
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.broadcastCopied)));
            }
          },
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = widget.recital;
    final air = ref.watch(onAirProvider);
    final sending = air.sendingTo(r.id) && !air.asGuest;
    final preview = ref.read(onAirProvider.notifier).publisher.preview;
    return Card(
      key: const Key('broadcast-panel'),
      margin: const EdgeInsets.only(top: NafarSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(NafarSpacing.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(l10n.broadcastTitle, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: NafarSpacing.xs),
          Text(r.fromPhone ? l10n.broadcastPhoneHint : l10n.broadcastEncoderHint,
              style: const TextStyle(color: NafarColors.textMuted, height: 1.4)),
          if (r.simulated) ...<Widget>[
            const SizedBox(height: NafarSpacing.sm),
            Text(l10n.broadcastSimulated,
                key: const Key('broadcast-simulated'), style: const TextStyle(color: NafarColors.simulated)),
          ],
          const SizedBox(height: NafarSpacing.md),
          if (r.fromPhone) ...<Widget>[
            if (sending)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(
                    color: NafarColors.stage,
                    child: preview != null && air.camera
                        ? RtcStreamView(preview, mirror: air.front, key: const Key('broadcast-preview'))
                        : const Center(child: Icon(Icons.graphic_eq, size: 48, color: NafarBrand.gold)),
                  ),
                ),
              )
            else
              SegmentedButton<bool>(
                key: const Key('broadcast-camera'),
                segments: <ButtonSegment<bool>>[
                  ButtonSegment<bool>(value: true, icon: const Icon(Icons.videocam), label: Text(l10n.broadcastCamera)),
                  ButtonSegment<bool>(
                      value: false, icon: const Icon(Icons.graphic_eq), label: Text(l10n.broadcastSoundOnly)),
                ],
                selected: <bool>{_camera},
                onSelectionChanged: (v) => setState(() => _camera = v.first),
              ),
            const SizedBox(height: NafarSpacing.md),
            if (sending) ...<Widget>[
              FilledButton.icon(
                key: const Key('broadcast-fullscreen'),
                icon: const Icon(Icons.fullscreen),
                label: Text(l10n.liveFullScreen),
                onPressed: () => LiveStageScreen.open(context, r.id),
              ),
              const SizedBox(height: NafarSpacing.sm),
              Row(children: <Widget>[
                IconButton.filledTonal(
                  key: const Key('broadcast-mute'),
                  icon: Icon(air.muted ? Icons.mic_off : Icons.mic),
                  onPressed: () => ref.read(onAirProvider.notifier).setMuted(!air.muted),
                ),
                const SizedBox(width: NafarSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('broadcast-stop'),
                    icon: const Icon(Icons.stop),
                    label: Text(l10n.broadcastStop),
                    onPressed: () => ref.read(onAirProvider.notifier).stop(),
                  ),
                ),
              ]),
            ] else
              FilledButton.icon(
                key: const Key('broadcast-start'),
                icon: const Icon(Icons.podcasts),
                label: Text(l10n.broadcastStart),
                onPressed: air.busy ? null : _start,
              ),
          ] else ...<Widget>[
            if (_ingest == null)
              OutlinedButton.icon(
                key: const Key('broadcast-encoder'),
                icon: const Icon(Icons.settings_input_antenna),
                label: Text(l10n.broadcastShowEncoder),
                onPressed: _busy || r.simulated ? null : _loadEncoder,
              )
            else ...<Widget>[
              Text(l10n.broadcastSecret, style: const TextStyle(color: NafarColors.danger, fontSize: 12.5)),
              _secret(l10n.broadcastServer, _ingest!.rtmpsUrl),
              _secret(l10n.broadcastKey, _ingest!.rtmpsKey, hidden: true),
            ],
            if (r.keepReplay) ...<Widget>[
              const SizedBox(height: NafarSpacing.sm),
              Text(l10n.broadcastReplayNote, style: const TextStyle(color: NafarColors.textMuted)),
            ],
          ],
          if (_error != null) WatchErrorText(_error!),
          if (air.error != null && air.recitalId == r.id) WatchErrorText(air.error!),
        ]),
      ),
    );
  }
}
