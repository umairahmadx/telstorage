/*
 * File: audio_player_view_model_test_helpers.dart
 * Description: Test-only state helpers for AudioPlayerViewModel.
 */

part of 'audio_player_view_model.dart';

/// Test-only helpers for [AudioPlayerViewModel].
extension AudioPlayerViewModelTestHelpers on AudioPlayerViewModel {
  // -- Test Helpers -----------------------------------------------------------

  @visibleForTesting
  void setMockPositionForTesting(Duration pos) {
    _position = pos;
    _updateCurrentLyric();
    notifyTestListeners();
  }

  @visibleForTesting
  void setMockDurationForTesting(Duration dur) {
    _duration = dur;
    notifyTestListeners();
  }

  @visibleForTesting
  void setMockPlaylistForTesting(List<FileRecord> list,
      [int initialIndex = 0]) {
    _playlist = List.unmodifiable(list);
    _currentIndex = initialIndex.clamp(0, list.isEmpty ? 0 : list.length - 1);
    _isInitialized = true;
    notifyTestListeners();
  }

  @visibleForTesting
  void handleTrackEndedForTesting() => _handleTrackEnded();
}
