import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Dictation into a text field, in French, that keeps listening through silences and recogniser restarts (the phone's recogniser
/// stops by itself) until the user closes the microphone. The field shows the end of what is being said.
class Dictation {
  Dictation(
      {required this.controller,
      required this.scroll,
      required this.isMounted,
      required this.onChange,
      required this.onError});

  final TextEditingController controller;
  final ScrollController scroll;
  final bool Function() isMounted;

  /// Called after each change of [listening] or of the text (the owner calls setState).
  final VoidCallback onChange;
  final void Function(String message) onError;

  final SpeechToText _speech = SpeechToText();
  bool listening = false;
  bool _want = false;
  String _base = '', _last = '';
  int _session = 0;
  bool _restarting = false;
  Timer? _watch;

  Future<void> toggle() async {
    if (listening) return stop();
    try {
      final ok = await _speech.initialize(
        onStatus: (s) {
          if ((s == 'done' || s == 'notListening') && _want) _restart();
        },
        onError: (e) {
          if (!_want) return;
          if (e.permanent && !_retryable(e.errorMsg)) {
            _want = false;
            _watch?.cancel();
            listening = false;
            if (isMounted()) onChange();
          } else {
            _restart();
          }
        },
      );
      if (!ok) {
        onError('Reconnaissance vocale indisponible sur ce telephone.');
        return;
      }
      _want = true;
      _base = controller.text.trim();
      listening = true;
      onChange();
      await _start();
      _watch?.cancel();
      _watch = Timer.periodic(const Duration(milliseconds: 700), (_) {
        if (_want && isMounted() && !_restarting && !_speech.isListening)
          _restart();
      });
    } catch (_) {
      _want = false;
      _watch?.cancel();
      listening = false;
      onError('Le micro n\'a pas pu demarrer.');
    }
  }

  bool _retryable(String m) =>
      m.contains('no_match') || m.contains('timeout') || m.contains('busy');

  Future<void> _restart() async {
    if (_restarting || !_want || !isMounted()) return;
    _restarting = true;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!_want || !isMounted()) return;
      try {
        await _speech.cancel();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!_want || !isMounted()) return;
      _base = controller.text.trim();
      await _start();
    } catch (_) {
      // the watchdog tries again
    } finally {
      _restarting = false;
    }
  }

  Future<void> _start() {
    final session = ++_session;
    _last = '';
    return _speech.listen(
      listenFor: const Duration(minutes: 30),
      pauseFor: const Duration(minutes: 30),
      listenOptions: SpeechListenOptions(
          partialResults: true,
          localeId: 'fr_FR',
          cancelOnError: false,
          listenMode: ListenMode.dictation),
      onResult: (r) {
        if (!isMounted() || !_want || session != _session) return;
        final w = r.recognizedWords.trim();
        if (w.isEmpty) return;
        if (_last.isNotEmpty &&
            _last.split(' ').first.toLowerCase() !=
                w.split(' ').first.toLowerCase()) {
          _base = _base.isEmpty ? _last : '$_base $_last';
        }
        _last = w;
        controller.text = _base.isEmpty ? w : '$_base $w';
        controller.selection =
            TextSelection.collapsed(offset: controller.text.length);
        onChange();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
        });
        if (r.finalResult) {
          _base = controller.text.trim();
          _last = '';
        }
      },
    );
  }

  Future<void> stop() async {
    _want = false;
    _watch?.cancel();
    try {
      await _speech.stop();
    } catch (_) {}
    listening = false;
    if (isMounted()) onChange();
  }

  /// Closes the microphone without any callback (for dispose).
  void dispose() {
    _want = false;
    _watch?.cancel();
    _speech.stop();
  }
}
