import 'dart:async';

/// A quiet C4J session for tests that exercise writes, not notifications.
/// Reply to the initial snapshot, then keep the next long poll pending until
/// the client disconnects. Call [hold] only after decoding the full RPC body.
class ChristieSubscription {
  final _longPoll = Completer<void>();
  final _video = Completer<void>();
  bool _sentSnapshot = false;

  bool hold(String method) {
    if (method == 'video:getInputInfo' && !_video.isCompleted) {
      _video.complete();
    }
    if (method != 'session:getNotifications') return false;
    if (!_sentSnapshot) {
      _sentSnapshot = true;
      return false;
    }
    _longPoll.complete();
    return true;
  }

  // Both independent background reads must be past the request decoder
  // before a write can invalidate the session or the test can dispose it.
  Future<void> get ready async {
    await _video.future;
    await _longPoll.future;
  }
}
