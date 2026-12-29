/*
 * File: video_player_view_model_lifecycle.dart
 * Description: Playback lifecycle helpers for VideoPlayerViewModel covering player cleanup and stale initialization guards.
 */

part of 'video_player_view_model.dart';

/// Lifecycle helpers shared by [VideoPlayerViewModel] playback transitions.
extension VideoPlayerViewModelLifecycle on VideoPlayerViewModel {
  void _cleanupPlayer() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    _subscriptions.clear();
    _player?.dispose();
    _player = null;
    _videoController = null;
  }

  /// Disposes [stale] only when it is still the active player, so an older
  /// initialization finishing late cannot tear down a newer track's player.
  void _cleanupStalePlayer(Player stale) {
    if (identical(_player, stale)) _cleanupPlayer();
  }
}
