import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../application/gate_controller.dart';
import '../domain/offline_gate.dart';

/// One entrance. Decisions are taken on the device from the signed list,
/// so the gate keeps working when the network drops; scans sync by themselves.
class GateScreen extends ConsumerStatefulWidget {
  const GateScreen({super.key, required this.eventVenueId});

  final String eventVenueId;

  @override
  ConsumerState<GateScreen> createState() => _GateScreenState();
}

class _GateScreenState extends ConsumerState<GateScreen> {
  final _input = TextEditingController();
  bool _entry = true;
  bool _lastWasEntry = true;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_busy) return; // the button and Enter must not both count
    final ctrl = ref.read(gateControllerProvider(widget.eventVenueId).notifier);
    setState(() {
      _busy = true;
      _lastWasEntry = _entry;
    });
    try {
      final d = await ctrl.check(_input.text, entry: _entry);
      if (d != null && mounted) _input.clear();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(gateControllerProvider(widget.eventVenueId));
    final ctrl = ref.read(gateControllerProvider(widget.eventVenueId).notifier);
    final snap = s.snapshot;
    final gate = s.gate;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.gatesTitle)),
      body: s.loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(NafarSpacing.gutter),
              children: <Widget>[
                if (s.error != null) _ErrorBanner(error: s.error!),
                if (gate == null) ...<Widget>[
                  Text(l10n.gateNoList),
                  const SizedBox(height: NafarSpacing.lg),
                  FilledButton.icon(
                    onPressed: ctrl.downloadList,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(l10n.gateDownloadList),
                  ),
                ] else ...<Widget>[
                  Text(
                    l10n.gateListInfo(
                      Fmt.shortDateTime(context, gate.generatedAt),
                      gate.ticketCount,
                    ),
                    style: const TextStyle(color: NafarColors.textMuted),
                  ),
                  const SizedBox(height: NafarSpacing.lg),
                  SegmentedButton<bool>(
                    segments: <ButtonSegment<bool>>[
                      ButtonSegment(
                        value: true,
                        label: Text(l10n.gateEntry),
                        icon: const Icon(Icons.login),
                      ),
                      ButtonSegment(
                        value: false,
                        label: Text(l10n.gateExit),
                        icon: const Icon(Icons.logout),
                      ),
                    ],
                    selected: <bool>{_entry},
                    onSelectionChanged: (v) => setState(() => _entry = v.first),
                  ),
                  const SizedBox(height: NafarSpacing.lg),
                  TextField(
                    controller: _input,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    textDirection: TextDirection.ltr,
                    maxLength: GateController.maxInputLength,
                    decoration: InputDecoration(
                      labelText: l10n.gateInputLabel,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _check(),
                  ),
                  const SizedBox(height: NafarSpacing.md),
                  FilledButton(
                    onPressed: _busy ? null : _check,
                    child: Text(l10n.gateCheck),
                  ),
                  const SizedBox(height: NafarSpacing.sm),
                  Text(
                    l10n.gateCameraSoon,
                    style: const TextStyle(color: NafarColors.textMuted),
                  ),
                  const SizedBox(height: NafarSpacing.xl),
                  if (s.lastDecision != null)
                    _DecisionBanner(
                      decision: s.lastDecision!,
                      entry: _lastWasEntry,
                    ),
                  const SizedBox(height: NafarSpacing.xl),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          s.pending == 0
                              ? l10n.gateSynced
                              : l10n.gatePending(s.pending),
                        ),
                      ),
                      if (s.pending > 0)
                        TextButton.icon(
                          onPressed: s.syncing ? null : ctrl.sync,
                          icon: const Icon(Icons.sync),
                          label: Text(l10n.gateSync),
                        ),
                    ],
                  ),
                  if ((snap?.flagged ?? 0) > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: NafarSpacing.sm),
                      child: Text(
                        l10n.gateFlagged(snap!.flagged),
                        style: const TextStyle(color: NafarColors.warning),
                      ),
                    ),
                  const SizedBox(height: NafarSpacing.lg),
                  OutlinedButton.icon(
                    onPressed: ctrl.downloadList,
                    icon: const Icon(Icons.refresh),
                    label: Text(l10n.gateRefreshList),
                  ),
                ],
              ],
            ),
    );
  }
}

class _DecisionBanner extends StatelessWidget {
  const _DecisionBanner({required this.decision, required this.entry});

  final GateDecision decision;
  final bool entry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ok = decision.result == GateResult.accepted;
    final text = switch (decision.result) {
      GateResult.accepted => entry ? l10n.gateAccepted : l10n.gateExitAccepted,
      GateResult.invalid => l10n.gateInvalid,
      GateResult.revoked => l10n.gateRevoked,
      GateResult.alreadyInside => l10n.gateAlreadyInside,
      GateResult.notInside => l10n.gateNotInside,
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(NafarSpacing.xl),
        decoration: BoxDecoration(
          color: ok ? NafarColors.successBg : NafarColors.dangerBg,
          borderRadius: BorderRadius.circular(NafarRadius.card),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              ok ? Icons.check_circle_outline : Icons.block,
              color: ok ? NafarColors.success : NafarColors.danger,
              size: 40,
            ),
            const SizedBox(width: NafarSpacing.lg),
            Expanded(
              child: Text(text, style: Theme.of(context).textTheme.titleMedium),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = switch (error) {
      'signature' || 'wrong_list' => l10n.gateListRefused,
      'key_changed' => l10n.gateKeyChanged,
      _ => errorMessage(context, error),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: NafarSpacing.lg),
      child: Text(text, style: const TextStyle(color: NafarColors.danger)),
    );
  }
}
