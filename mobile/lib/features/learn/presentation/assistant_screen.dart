import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../data/assistant_repository.dart';
import '../data/learn_content.dart';
import '../data/voice.dart';
import 'learn_widgets.dart';
import 'waxtaan_screen.dart' show openExternal;

/// Ask by voice or in writing. The server's assistant answers when it has one; otherwise (or
/// offline) the app points to its own guides. The answer can be read aloud by the phone.
class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key, this.open = openExternal});

  /// Opens a source page in the browser (replaced in tests).
  final Future<bool> Function(Uri url) open;

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _question = TextEditingController();
  bool _listening = false;
  bool _asking = false;
  bool _speaking = false;
  String? _micError;
  late final VoiceIO _voice = ref.read(voiceProvider);

  /// The last answer and places to open. Without the server's assistant the answer is made of the
  /// passages of the guides that match best ([_fromGuides]); null when nothing matches.
  String? _answer;
  List<String>? _places;
  List<GuidePassage> _passages = const <GuidePassage>[];
  bool _fromGuides = false;
  List<AssistantSource> _sources = const <AssistantSource>[];

  @override
  void initState() {
    super.initState();
    _voice; // read now: no ref in dispose
  }

  @override
  void dispose() {
    _question.dispose();
    _voice.stopListening();
    _voice.stopSpeaking();
    super.dispose();
  }

  Future<void> _toggleMic() async {
    final voice = _voice;
    if (_listening) {
      await voice.stopListening();
      setState(() => _listening = false);
      if (_question.text.trim().length > 1) await _ask();
      return;
    }
    final lang = learnLang(context);
    final micDenied = context.l10n.learnAssistantMicDenied;
    await voice.stopSpeaking();
    final ok = await voice.listen(lang, onText: (t) {
      if (mounted) setState(() => _question.text = t);
    }, onDone: () {
      if (!mounted || !_listening) return;
      setState(() => _listening = false);
      if (_question.text.trim().length > 1) _ask();
    });
    if (!mounted) return;
    setState(() {
      _listening = ok;
      _micError = ok ? null : micDenied;
    });
  }

  Future<void> _ask() async {
    final q = _question.text.trim();
    if (q.length < 2 || _asking) return;
    FocusScope.of(context).unfocus();
    final lang = learnLang(context);
    setState(() {
      _asking = true;
      _answer = null;
      _places = null;
      _passages = const <GuidePassage>[];
      _sources = const <AssistantSource>[];
    });
    final passages = searchGuides(lang, q);
    String? answer;
    List<String> places;
    var sources = const <AssistantSource>[];
    var fromGuides = false;
    try {
      final a = await ref.read(assistantRepositoryProvider)
          .ask(q, lang, context: <String>[for (final p in passages) p.forModel]);
      answer = a.answer;
      sources = a.sources;
      places = <String>[...a.open];
      for (final id in placesFor(lang, q, passages)) {
        if (places.length < 3 && !places.contains(id)) places.add(id);
      }
    } on ApiException {
      // No assistant on the server, no network or no session: answer with the guides' own words.
      fromGuides = passages.isNotEmpty;
      places = placesFor(lang, q, passages);
    }
    if (!mounted) return;
    setState(() {
      _asking = false;
      _answer = answer;
      _places = places;
      _fromGuides = fromGuides;
      _sources = sources;
      _passages = fromGuides ? passages.take(2).toList() : const <GuidePassage>[];
    });
  }

  Future<void> _toggleSpeak(String text) async {
    final voice = _voice;
    if (_speaking) {
      await voice.stopSpeaking();
      setState(() => _speaking = false);
      return;
    }
    final lang = learnLang(context);
    setState(() => _speaking = true);
    await voice.speak(text, lang);
    if (mounted) setState(() => _speaking = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final answer = _answer;
    final places = _places;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.learnAssistantTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, NafarSpacing.sm, NafarSpacing.gutter, NafarSpacing.xxxl),
        children: <Widget>[
          Center(
            child: Semantics(
              button: true,
              label: _listening ? l10n.learnAssistantStop : l10n.learnAssistantMic,
              child: InkWell(
                key: const Key('assistant-mic'),
                customBorder: const CircleBorder(),
                onTap: _toggleMic,
                child: Container(
                  width: 96,
                  height: 96,
                  margin: const EdgeInsets.symmetric(vertical: NafarSpacing.lg),
                  decoration: BoxDecoration(
                    color: _listening ? NafarBrand.gold : NafarBrand.emerald,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(_listening ? Icons.stop_rounded : Icons.mic_none_rounded,
                      size: 42, color: _listening ? NafarBrand.navy : NafarBrand.gold),
                ),
              ),
            ),
          ),
          Center(
            child: Text(
              _listening ? l10n.learnAssistantListening : l10n.learnAssistantSubtitle,
              style: const TextStyle(color: NafarColors.textMuted),
            ),
          ),
          if (_micError != null) ...<Widget>[
            const SizedBox(height: NafarSpacing.sm),
            Center(child: Text(_micError!, style: const TextStyle(color: NafarColors.danger))),
          ],
          const SizedBox(height: NafarSpacing.xl),
          TextField(
            key: const Key('assistant-question'),
            controller: _question,
            minLines: 1,
            maxLines: 4,
            maxLength: 600,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _ask(),
            decoration: InputDecoration(
              hintText: l10n.learnAssistantHint,
              counterText: '',
              suffixIcon: IconButton(
                key: const Key('assistant-ask'),
                tooltip: l10n.learnAssistantAsk,
                icon: const Icon(Icons.send_rounded),
                onPressed: _ask,
              ),
            ),
          ),
          const SizedBox(height: NafarSpacing.lg),
          if (_asking)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(children: <Widget>[
                const CircularProgressIndicator(),
                const SizedBox(height: NafarSpacing.sm),
                Text(l10n.learnAssistantSearching,
                    key: const Key('assistant-searching'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: NafarColors.textMuted)),
              ]),
            ),
          if (answer != null && answer.isNotEmpty)
            Container(
              key: const Key('assistant-answer'),
              padding: const EdgeInsets.all(NafarSpacing.lg),
              decoration: BoxDecoration(
                color: NafarColors.surface,
                borderRadius: BorderRadius.circular(NafarRadius.card),
                border: Border.all(color: NafarColors.border),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(answer, style: const TextStyle(fontSize: 16, height: 1.5)),
                const SizedBox(height: NafarSpacing.sm),
                TextButton.icon(
                  key: const Key('assistant-speak'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  icon: Icon(_speaking ? Icons.stop_rounded : Icons.volume_up_outlined),
                  label: Text(_speaking ? l10n.learnAssistantStop : l10n.learnAssistantSpeak),
                  onPressed: () => _toggleSpeak(answer),
                ),
                if (_sources.isNotEmpty) ...<Widget>[
                  const Divider(height: NafarSpacing.lg),
                  Text(l10n.learnAssistantSources,
                      style: const TextStyle(color: NafarColors.textMuted, fontSize: 13, fontWeight: FontWeight.w600)),
                  for (final (i, src) in _sources.indexed)
                    InkWell(
                      key: Key('assistant-source-$i'),
                      onTap: () => widget.open(Uri.parse(src.url)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: <Widget>[
                          const Icon(Icons.public, size: 18, color: NafarBrand.emerald),
                          const SizedBox(width: NafarSpacing.sm),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                              Text(src.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text(Uri.parse(src.url).host.replaceFirst('www.', ''),
                                  style: const TextStyle(color: NafarColors.textMuted, fontSize: 12)),
                            ]),
                          ),
                          const Icon(Icons.open_in_new, size: 16, color: NafarColors.textMuted),
                        ]),
                      ),
                    ),
                ],
              ]),
            ),
          if (_fromGuides && _passages.isNotEmpty)
            Container(
              key: const Key('assistant-guide-answer'),
              padding: const EdgeInsets.all(NafarSpacing.lg),
              decoration: BoxDecoration(
                color: NafarColors.surface,
                borderRadius: BorderRadius.circular(NafarRadius.card),
                border: Border.all(color: NafarColors.border),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(l10n.learnAssistantFromGuide(_passages.first.topicTitle),
                    style: const TextStyle(color: NafarColors.textMuted, fontSize: 13, fontWeight: FontWeight.w600)),
                for (final p in _passages) ...<Widget>[
                  const SizedBox(height: NafarSpacing.sm),
                  Text(p.topicId == _passages.first.topicId ? p.title : '${p.topicTitle} · ${p.title}',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(p.text, style: const TextStyle(fontSize: 16, height: 1.5)),
                ],
                const SizedBox(height: NafarSpacing.sm),
                TextButton.icon(
                  key: const Key('assistant-speak'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  icon: Icon(_speaking ? Icons.stop_rounded : Icons.volume_up_outlined),
                  label: Text(_speaking ? l10n.learnAssistantStop : l10n.learnAssistantSpeak),
                  onPressed: () => _toggleSpeak(<String>[for (final p in _passages) '${p.title}. ${p.text}'].join(' ')),
                ),
              ]),
            ),
          if (places != null) ...<Widget>[
            if (answer == null && !_fromGuides)
              Text(places.isEmpty ? l10n.learnAssistantNoMatch : l10n.learnAssistantOffline,
                  key: const Key('assistant-offline'), style: const TextStyle(fontSize: 15.5)),
            if (places.isNotEmpty) ...<Widget>[
              if (answer != null || _fromGuides)
                LearnHeading(l10n.learnAssistantSeeAlso)
              else
                const SizedBox(height: NafarSpacing.md),
              for (final id in places)
                if (learnPlace(context, id) case final place?)
                  LearnTile(
                    key: Key('assistant-open-$id'),
                    icon: learnIcon(id),
                    title: place.label,
                    subtitle: learnTopic(learnLang(context), id)?.subtitle ?? '',
                    onTap: () => place.open(context),
                  ),
            ],
          ],
          const SizedBox(height: NafarSpacing.xl),
          LearnNote(l10n.learnAssistantDisclaimer),
        ],
      ),
    );
  }
}
