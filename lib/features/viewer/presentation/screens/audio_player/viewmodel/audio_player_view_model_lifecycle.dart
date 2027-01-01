/*
 * File: audio_player_view_model_lifecycle.dart
 * Description: Playback lifecycle helpers for AudioPlayerViewModel including state resets and full stop cleanup.
 */

part of 'audio_player_view_model.dart';

/// Lifecycle helpers shared by [AudioPlayerViewModel] playback transitions.
extension AudioPlayerViewModelLifecycle on AudioPlayerViewModel {
  /// Resets per-track metadata and playback state before loading a new track.
  void _resetTrackState() {
    _errorMessage = null;
    _isInitialized = false;
    _isPlaying = false;
    _isBuffering = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _buffered = const [];
    _cachedChunks = const {};
    _mergedBuffered = const [];
    _lyrics = const [];
    _currentLyricIndex = -1;
    _lyricsOffset = Duration.zero;
    _isLoadingLyrics = true;
  }

  /// Disposes [stale] only when it is still the active player, so an older
  /// initialization finishing late cannot tear down a newer track's player.
  void _cleanupStalePlayer(Player stale) {
    if (identical(_player, stale)) _cleanupPlayer();
  }

  /// Stops playback, releases the active player, and clears stale track state.
  void _stopPlayback() {
    _initGeneration++;
    _registration?.dispose();
    _registration = null;
    _cleanupPlayer();
    _resetTrackState();
    _isLoadingLyrics = false;
    unawaited(WakelockPlus.disable().catchError((_) {}));
  }
}

Player _createDefaultPlayer() => Player(
      configuration: const PlayerConfiguration(
        osc: false,
        logLevel: MPVLogLevel.warn,
      ),
    );
