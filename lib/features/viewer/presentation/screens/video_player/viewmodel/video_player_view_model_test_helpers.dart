/*
 * File: video_player_view_model_test_helpers.dart
 * Description: Test-only state helpers for VideoPlayerViewModel.
 */

part of 'video_player_view_model.dart';

Future<PlayableMediaSource> Function(
  FileRecord file, {
  void Function(double progress, String status)? onProgress,
})? _mediaSourceLoaderOverride;
Player Function()? _playerFactoryOverride;
VideoController Function(
  Player player,
  VideoControllerConfiguration configuration,
)? _videoControllerFactoryOverride;

/// Test-only helpers for [VideoPlayerViewModel].
extension VideoPlayerViewModelTestHelpers on VideoPlayerViewModel {
  /// Overrides lifecycle dependencies so tests can drive initialization races.
  void setVideoLifecycleHooksForTesting({
    Future<PlayableMediaSource> Function(
      FileRecord file, {
      void Function(double progress, String status)? onProgress,
    })? mediaSourceLoader,
    Player Function()? playerFactory,
    VideoController Function(
      Player player,
      VideoControllerConfiguration configuration,
    )? videoControllerFactory,
  }) {
    _mediaSourceLoaderOverride = mediaSourceLoader;
    _playerFactoryOverride = playerFactory;
    _videoControllerFactoryOverride = videoControllerFactory;
  }

  /// Sets mock in-flight prefetch progress for unit testing.
  void setMockInFlightProgressForTesting(
      {required Map<int, double> fractions, required int bytes}) {
    _bufferSync.setMockInFlightProgress(fractions: fractions, bytes: bytes);
    _bufferSync.compute(_duration, _buffered);
    notifyTestListeners();
  }

  /// Sets mock cached chunks for unit tests.
  void setMockCachedChunksForTesting(Set<int> chunks) {
    _bufferSync.setMockCachedChunks(chunks);
    _bufferSync.compute(_duration, _buffered);
    notifyTestListeners();
  }

  /// Sets mock duration for unit tests.
  void setMockDurationForTesting(Duration d) {
    _duration = d;
    _bufferSync.compute(_duration, _buffered);
    notifyTestListeners();
  }

  /// Sets mock position for unit tests.
  void setMockPositionForTesting(Duration p) => _position = p;

  /// Sets mock video dimensions for unit tests.
  void setMockDimensionsForTesting(int w, int h) {
    _videoWidth = w;
    _videoHeight = h;
  }

  /// Sets mock player and controller for unit tests.
  void setPlayerForTesting(Player p, VideoController vc) {
    _player = p;
    _videoController = vc;
    _isInitialized = true;
    _attachPlayerListeners();
  }

  /// Sets only the active mock player for unit tests.
  @visibleForTesting
  void setMockPlayerOnlyForTesting(Player p) {
    _player = p;
  }

  /// Exercises the stale-generation cleanup guard for unit tests.
  @visibleForTesting
  void cleanupStalePlayerForTesting(Player stale) => _cleanupStalePlayer(stale);
}
