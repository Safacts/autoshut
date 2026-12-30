enum LocalBrowserCommand { status, setIdle, setSchedule, clearSchedule, stop }

typedef LocalBrowserHandler = Future<Map<String, Object?>> Function(LocalBrowserCommand command, Object? value);

abstract class LocalBrowserControl {
  Uri get address;
  String? get pairingCode;
  bool get paired;
  void issuePairingCode();
  Future<void> close();
}
