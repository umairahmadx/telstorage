/*
 * File: media_source_native.dart
 * Description: Native playable media source backed by the loopback HTTP range server.
 */

import 'package:media_kit/media_kit.dart';

import '../models/file_record.dart';
import 'video_stream_server.dart';

/// A prepared media source plus the optional stream registration to release.
class PlayableMediaSource {
  /// Media descriptor passed to the media_kit player.
  final Media media;

  /// Active stream registration for native loopback playback; null on web.
  final StreamRegistration? registration;

  /// Constructs PlayableMediaSource.
  const PlayableMediaSource({required this.media, this.registration});
}

/// Starts the loopback stream server and resolves a playable URL for [file].
Future<PlayableMediaSource> createPlayableMediaSource(
  FileRecord file, {
  void Function(double progress, String status)? onProgress,
}) async {
  await VideoStreamServer.instance.start();
  final registration = VideoStreamServer.instance.registerFile(file);
  final streamUrl = VideoStreamServer.instance.getStreamUrl(
    file.fileId,
    file.name,
  );
  return PlayableMediaSource(
    media: Media(streamUrl),
    registration: registration,
  );
}
