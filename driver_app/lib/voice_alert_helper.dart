import 'voice_alert_stub.dart'
    if (dart.library.js_interop) 'voice_alert_web.dart' as impl;

/// Helper Notifikasi Suara Bahasa Indonesia (Web SpeechSynthesis di Chrome + fallback aman).
class VoiceAlertHelper {
  VoiceAlertHelper._();
  static final VoiceAlertHelper instance = VoiceAlertHelper._();

  bool enabled = true;

  void speakIndonesian(String text) {
    if (!enabled || text.trim().isEmpty) return;
    impl.speakId(text.trim());
  }
}
