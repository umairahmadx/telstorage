/*
 * File: audio_player_view_model_test_helpers.dart
 * Description: Test-only state helpers for AudioPlayerViewModel.
 */

part of 'audio_player_view_model.dart';

Future<PlayableMediaSource> Function(
  FileRecord file, {
  void Function(double progress, String status)? onProgress,
})? _mediaSourceLoaderOverride;
Player Function()? _playerFactoryOverride;

/// Test-only helpers for [AudioPlayerViewModel].
extension AudioPlayerViewModelTestHelpers on AudioPlayerViewModel {
  // -- Test Helpers -----------------------------------------------------------

  /// Overrides playback dependencies so tests can verify player setup.
  void setAudioLifecycleHooksForTesting({
    Future<PlayableMediaSource> Function(
      FileRecord file, {
      void Function(double progress, String status)? onProgress,
    })? mediaSourceLoader,
    Player Function()? playerFactory,
  }) {
    _mediaSourceLoaderOverride = mediaSourceLoader;
    _playerFactoryOverride = playerFactory;
  }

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
  void setMockPlayerForTesting(Player player) {
    _player = player;
  }

  @visibleForTesting
  void setMockPlaybackActiveForTesting() {
    _isInitialized = true;
    _isPlaying = true;
    _isBuffering = true;
    _isLoadingLyrics = true;
    _position = const Duration(seconds: 30);
    _duration = const Duration(minutes: 3);
    _buffered = const [
      DurationRange(Duration.zero, Duration(seconds: 30)),
    ];
    _mergedBuffered = _buffered;
    _cachedChunks = const {0};
    _currentLyricIndex = 0;
    _errorMessage = 'stale';
    notifyTestListeners();
  }

  @visibleForTesting
  void cleanupStalePlayerForTesting(Player stale) => _cleanupStalePlayer(stale);

  @visibleForTesting
  void handleTrackEndedForTesting() => _handleTrackEnded();
}
