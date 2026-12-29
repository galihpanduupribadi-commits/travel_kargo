import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('window')
external JSObject get _window;

bool isSpeechSupported() {
  try {
    return _window.hasProperty('SpeechRecognition'.toJS).toDart ||
        _window.hasProperty('webkitSpeechRecognition'.toJS).toDart;
  } catch (_) {
    return false;
  }
}

void startListeningId({
  required void Function(String transcript) onResult,
  required void Function(String error) onError,
  required void Function() onEnd,
}) {
  try {
    final ctor = _window.hasProperty('SpeechRecognition'.toJS).toDart
        ? _window.getProperty('SpeechRecognition'.toJS)
        : _window.getProperty('webkitSpeechRecognition'.toJS);
    if (ctor == null || ctor.isUndefinedOrNull) {
      onError('SpeechRecognition tidak tersedia di browser ini.');
      onEnd();
      return;
    }

    final rec = (ctor as JSFunction).callAsConstructor<JSObject>();
    rec.setProperty('lang'.toJS, 'id-ID'.toJS);
    rec.setProperty('interimResults'.toJS, false.toJS);
    rec.setProperty('maxAlternatives'.toJS, 1.toJS);

    rec.setProperty(
      'onresult'.toJS,
      ((JSObject event) {
        try {
          final results = event.getProperty('results'.toJS) as JSObject;
          final first = results.getProperty('0'.toJS) as JSObject;
          final alt = first.getProperty('0'.toJS) as JSObject;
          final transcript =
              (alt.getProperty('transcript'.toJS) as JSString).toDart;
          onResult(transcript);
        } catch (_) {}
      }).toJS,
    );

    rec.setProperty(
      'onerror'.toJS,
      ((JSObject event) {
        try {
          final err = (event.getProperty('error'.toJS) as JSString).toDart;
          onError('Gagal menangkap suara ($err).');
        } catch (_) {
          onError('Gagal menangkap suara.');
        }
      }).toJS,
    );

    rec.setProperty(
      'onend'.toJS,
      (() {
        onEnd();
      }).toJS,
    );

    rec.callMethod('start'.toJS);
  } catch (e) {
    onError('Voice-to-Text tidak dapat dimulai: $e');
    onEnd();
  }
}
