/*
 * File: media_source_web.dart
 * Description: Web playable media source loading Telegram chunks into an in-memory blob URL.
 */

import 'package:media_kit/media_kit.dart';

import '../models/file_record.dart';
import '../utils/app_logger.dart';
import 'service_locator.dart';
import 'telegram_rate_limiter.dart';
import 'video_stream_server.dart';

/// A prepared media source plus the optional stream registration to release.
class PlayableMediaSource {
  /// Media descriptor passed to the media_kit player.
  final Media media;

  /// Always null on web where the loopback server is unavailable.
  final StreamRegistration? registration;

  /// Constructs PlayableMediaSource.
  const PlayableMediaSource({required this.media, this.registration});
}

/// Downloads all chunks for [file] and builds a browser blob-backed [Media].
Future<PlayableMediaSource> createPlayableMediaSource(
  FileRecord file, {
  void Function(double progress, String status)? onProgress,
}) async {
  AppLogger.i(
    'Loading web media source for ${file.name}',
    tag: 'MediaSourceWeb',
  );
  final bytes = await ServiceLocator.instance.downloadService.downloadFile(
    file,
    (progress, status) => onProgress?.call(progress, status),
    priority: RequestPriority.immediate,
  );
  final mimeType = VideoStreamServer.resolveMimeType(file.name, file.mimeType);
  final media = await Media.memory(bytes, type: mimeType);
  return PlayableMediaSource(media: media, registration: null);
}
