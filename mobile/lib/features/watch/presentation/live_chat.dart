import 'package:flutter/material.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';

/// Bright, readable colours for names in the chat, picked from the name (same person, same
/// colour). The host is always gold.
const chatColors = <Color>[
  Color(0xFF7FE0C8), // mint
  Color(0xFFFFB86B), // orange
  Color(0xFFC3B1FF), // lavender
  Color(0xFF86CCFF), // sky
  Color(0xFFFF9DB8), // rose
  Color(0xFFB6E57A), // lime
  Color(0xFFFFDC73), // sun
  Color(0xFF7DE8F2), // lagoon
];

Color chatColorFor(String name) {
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return chatColors[h % chatColors.length];
}

/// One comment of a live: a soft bubble, the initial in the person's colour, their name in
/// colour, the text in ivory. Readable over any picture.
class LiveChatLine extends StatelessWidget {
  const LiveChatLine(this.message, {super.key, this.onDelete, this.onPerson});

  final ChatMessage message;

  /// Long press on someone else's message: block them.
  final VoidCallback? onPerson;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final color = m.isHost ? NafarBrand.gold : chatColorFor(m.displayName);
    final initial = m.displayName.trim().isEmpty ? '?' : m.displayName.trim().characters.first.toUpperCase();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: 0.9),
            boxShadow: <BoxShadow>[BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 8)],
          ),
          child: Text(initial,
              style: const TextStyle(color: NafarBrand.navy, fontWeight: FontWeight.w900, fontSize: 12.5)),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: GestureDetector(
            onLongPress: onPerson,
            child: Container(
            padding: const EdgeInsets.fromLTRB(11, 6, 11, 7),
            decoration: BoxDecoration(
              color: const Color(0x66081A24),
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(16),
                topLeft: Radius.circular(5),
              ),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: <
                Widget>[
              Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Flexible(
                  child: Text(m.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12.5)),
                ),
                if (m.isHost) ...<Widget>[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration:
                        BoxDecoration(color: NafarBrand.gold, borderRadius: BorderRadius.circular(6)),
                    child: Text(context.l10n.liveHostTag,
                        style: const TextStyle(color: NafarBrand.navy, fontSize: 10, fontWeight: FontWeight.w900)),
                  ),
                ],
              ]),
              const SizedBox(height: 1),
              Text(m.body, style: const TextStyle(color: NafarBrand.ivory, height: 1.3)),
            ]),
          ),
          ),
        ),
        if (onDelete != null)
          InkWell(
            key: Key('chat-delete-${m.id}'),
            onTap: onDelete,
            child: const Padding(
                padding: EdgeInsets.all(4), child: Icon(Icons.close, size: 16, color: NafarColors.onStageMuted)),
          ),
      ]),
    );
  }
}
