import 'dart:js_interop';

@JS('window.speechSynthesis')
external JSObject? get _speechSynthesis;

@JS('SpeechSynthesisUtterance')
extension type _SpeechSynthesisUtterance._(JSObject _) implements JSObject {
  external factory _SpeechSynthesisUtterance(String text);
  external set lang(String value);
  external set rate(num value);
}

extension on JSObject {
  external void cancel();
  external void speak(_SpeechSynthesisUtterance utterance);
}

void speakId(String text) {
  try {
    final synth = _speechSynthesis;
    if (synth == null) return;
    synth.cancel();
    final utt = _SpeechSynthesisUtterance(text)
      ..lang = 'id-ID'
      ..rate = 1.02;
    synth.speak(utt);
  } catch (_) {}
}
