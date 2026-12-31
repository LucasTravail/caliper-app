import 'package:flutter/material.dart';

import 'dictation.dart';

/// The ways to answer a question of the assistant other than its own answer: so that the user never has to give a value
/// he is not sure of.
enum OtherKind { unknown, unclear, free }

/// What is sent to the assistant for each of them (the instructions of the AI, from Vernier 0.3, know these words).
String otherAnswerText(OtherKind k, [String free = '']) => switch (k) {
      OtherKind.unknown => 'Je ne sais pas',
      OtherKind.unclear =>
        'JE N\'AI PAS COMPRIS la question : repose-la autrement, plus simplement, avec un dessin',
      OtherKind.free => '(reponse libre) ${free.trim()}',
    };

/// What the user sees in place of the answer.
String otherAnswerShort(OtherKind k, [String free = '']) => switch (k) {
      OtherKind.unknown => 'Je ne sais pas',
      OtherKind.unclear => 'Pas compris : a reformuler',
      OtherKind.free => free.trim(),
    };

/// "Autre reponse" under a question: I do not know / I did not understand / my own words (typed or dictated).
/// Returns the text to send, or null if the user changed his mind.
Future<({OtherKind kind, String text, String shown})?> askOtherAnswer(
    BuildContext context, String question) async {
  final kind = await showModalBottomSheet<OtherKind>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(question,
              style: Theme.of(ctx).textTheme.titleSmall,
              textAlign: TextAlign.center),
        ),
        ListTile(
          leading: const Icon(Icons.help_outline),
          title: const Text('Je n\'ai pas compris la question'),
          subtitle: const Text('L\'IA la repose autrement, avec un dessin.'),
          onTap: () => Navigator.pop(ctx, OtherKind.unclear),
        ),
        ListTile(
          leading: const Icon(Icons.do_not_disturb_alt_outlined),
          title: const Text('Je ne sais pas'),
          subtitle: const Text(
              'L\'IA cherche une autre facon, ou fait une hypothese et le dit.'),
          onTap: () => Navigator.pop(ctx, OtherKind.unknown),
        ),
        ListTile(
          leading: const Icon(Icons.record_voice_over_outlined),
          title: const Text('Repondre avec mes mots'),
          subtitle: const Text('A l\'ecrit ou a la voix, meme pour corriger la question.'),
          onTap: () => Navigator.pop(ctx, OtherKind.free),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (kind == null || !context.mounted) return null;
  if (kind != OtherKind.free) {
    return (kind: kind, text: otherAnswerText(kind), shown: otherAnswerShort(kind));
  }
  final free = await showDialog<String>(
      context: context, builder: (_) => _FreeAnswer(question: question));
  if (free == null || free.trim().isEmpty) return null;
  return (
    kind: kind,
    text: otherAnswerText(kind, free),
    shown: otherAnswerShort(kind, free)
  );
}

class _FreeAnswer extends StatefulWidget {
  const _FreeAnswer({required this.question});
  final String question;

  @override
  State<_FreeAnswer> createState() => _FreeAnswerState();
}

class _FreeAnswerState extends State<_FreeAnswer> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  String? _error;
  late final Dictation _dictation = Dictation(
    controller: _text,
    scroll: _scroll,
    isMounted: () => mounted,
    onChange: () => setState(() {}),
    onError: (m) {
      if (mounted) setState(() => _error = m);
    },
  );

  @override
  void dispose() {
    _dictation.dispose();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Votre reponse'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(widget.question, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          TextField(
            controller: _text,
            scrollController: _scroll,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: 'Ex. : la poulie n\'a pas d\'epaulement, il faut...',
              suffixIcon: IconButton(
                tooltip: 'Dicter',
                onPressed: _dictation.toggle,
                icon: Icon(_dictation.listening ? Icons.mic : Icons.mic_none),
              ),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () async {
              if (_dictation.listening) await _dictation.stop();
              if (context.mounted) Navigator.pop(context, _text.text);
            },
            child: const Text('Valider'),
          ),
        ],
      );
}
