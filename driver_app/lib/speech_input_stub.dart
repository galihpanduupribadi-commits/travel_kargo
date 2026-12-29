bool isSpeechSupported() => false;

void startListeningId({
  required void Function(String transcript) onResult,
  required void Function(String error) onError,
  required void Function() onEnd,
}) {
  onError('Browser/platform ini belum mendukung rekaman suara otomatis.');
  onEnd();
}
