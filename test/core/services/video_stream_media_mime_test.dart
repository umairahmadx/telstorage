/*
 * File: video_stream_media_mime_test.dart
 * Description: Regression tests ensuring streaming and web blob media resolve MIME types for every categorized audio and video extension.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/video_stream_server.dart';
import 'package:telstorage/core/utils/file_category_helper.dart';

void main() {
  group('VideoStreamServer resolveMimeType categorized extensions', () {
    test('resolves the expected MIME type for newly supported extensions', () {
      const expected = {
        'track.wma': 'audio/x-ms-wma',
        'track.aiff': 'audio/aiff',
        'track.alac': 'audio/mp4',
        'clip.m4v': 'video/mp4',
        'clip.avi': 'video/x-msvideo',
        'clip.flv': 'video/x-flv',
        'clip.wmv': 'video/x-ms-wmv',
        'clip.3gp': 'video/3gpp',
        'clip.ts': 'video/mp2t',
        'clip.mpeg': 'video/mpeg',
        'clip.mpg': 'video/mpeg',
      };
      for (final entry in expected.entries) {
        expect(
          VideoStreamServer.resolveMimeType(entry.key, null),
          equals(entry.value),
          reason: entry.key,
        );
        expect(
          VideoStreamServer.resolveMimeType(
              entry.key, 'application/octet-stream'),
          equals(entry.value),
          reason: 'generic MIME should fall back to ${entry.key}',
        );
      }
    });

    test('every categorized audio and video extension resolves its family', () {
      for (final ext in audioFileExtensions) {
        expect(
          VideoStreamServer.resolveMimeType('media.$ext', null),
          startsWith('audio/'),
          reason: 'audio extension .$ext',
        );
      }
      for (final ext in videoFileExtensions) {
        expect(
          VideoStreamServer.resolveMimeType('media.$ext', null),
          startsWith('video/'),
          reason: 'video extension .$ext',
        );
      }
    });

    test('handles uppercase extensions and filenames without extension', () {
      expect(
        VideoStreamServer.resolveMimeType('CLIP.WMA', null),
        equals('audio/x-ms-wma'),
      );
      expect(
        VideoStreamServer.resolveMimeType('no_extension', null),
        equals('video/mp4'),
      );
    });
  });
}
