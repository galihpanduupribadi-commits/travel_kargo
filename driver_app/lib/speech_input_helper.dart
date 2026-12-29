import 'speech_input_stub.dart'
    if (dart.library.js_interop) 'speech_input_web.dart' as impl;

/// Helper Voice-to-Text (Bahasa Indonesia `id-ID`) untuk catatan bongkar-muat hands-free.
class SpeechInputHelper {
  SpeechInputHelper._();
  static final SpeechInputHelper instance = SpeechInputHelper._();

  bool get isSupported => impl.isSpeechSupported();

  void startListening({
    required void Function(String transcript) onResult,
    required void Function(String error) onError,
    required void Function() onEnd,
  }) {
    impl.startListeningId(
      onResult: onResult,
      onError: onError,
      onEnd: onEnd,
    );
  }
}
